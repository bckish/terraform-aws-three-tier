terraform {
  required_providers { aws = { source = "hashicorp/aws" } }
}
variable "name" { type = string }
variable "vpc_id" { type = string }
variable "data_subnet_ids" { type = list(string) }
variable "app_subnet_cidrs" { type = list(string) }
variable "client_role_arn" { type = string }

resource "aws_security_group" "efs" {
  name        = "${var.name}-efs"
  description = "NFS from private application subnets only"
  vpc_id      = var.vpc_id
}
resource "aws_vpc_security_group_ingress_rule" "nfs" {
  for_each          = toset(var.app_subnet_cidrs)
  security_group_id = aws_security_group.efs.id
  cidr_ipv4         = each.value
  from_port         = 2049
  to_port           = 2049
  ip_protocol       = "tcp"
}
resource "aws_efs_file_system" "shared" {
  encrypted        = true
  performance_mode = "generalPurpose"
  throughput_mode  = "bursting"
  lifecycle_policy { transition_to_ia = "AFTER_30_DAYS" }
  tags = { Name = "${var.name}-shared" }
}
resource "aws_efs_mount_target" "private" {
  count           = length(var.data_subnet_ids)
  file_system_id  = aws_efs_file_system.shared.id
  subnet_id       = var.data_subnet_ids[count.index]
  security_groups = [aws_security_group.efs.id]
}
resource "aws_efs_access_point" "checkout" {
  file_system_id = aws_efs_file_system.shared.id
  posix_user {
    uid = 10001
    gid = 10001
  }
  root_directory {
    path = "/checkout"
    creation_info {
      owner_uid   = 10001
      owner_gid   = 10001
      permissions = "0750"
    }
  }
}
resource "aws_efs_file_system_policy" "shared" {
  file_system_id = aws_efs_file_system.shared.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyNonTLS", Effect = "Deny", Principal = "*", Action = "elasticfilesystem:*", Resource = aws_efs_file_system.shared.arn
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      {
        Sid       = "AllowScopedClient"
        Effect    = "Allow"
        Principal = { AWS = var.client_role_arn }
        Action    = ["elasticfilesystem:ClientMount", "elasticfilesystem:ClientWrite"]
        Resource  = aws_efs_file_system.shared.arn
        Condition = {
          StringEquals = { "elasticfilesystem:AccessPointArn" = aws_efs_access_point.checkout.arn }
          Bool         = { "aws:SecureTransport" = "true", "elasticfilesystem:AccessedViaMountTarget" = "true" }
        }
      }
    ]
  })
  lifecycle {
    precondition {
      condition     = var.client_role_arn != null
      error_message = "An approved workload IAM role is required for EFS client access."
    }
  }
}

output "controls" {
  value = {
    encrypted     = aws_efs_file_system.shared.encrypted
    mount_targets = length(aws_efs_mount_target.private)
    uid           = one(aws_efs_access_point.checkout.posix_user).uid
    path          = one(aws_efs_access_point.checkout.root_directory).path
    permissions   = one(one(aws_efs_access_point.checkout.root_directory).creation_info).permissions
    ingress_cidrs = [for rule in aws_vpc_security_group_ingress_rule.nfs : rule.cidr_ipv4]
    ingress_ports = distinct([for rule in aws_vpc_security_group_ingress_rule.nfs : rule.from_port])
  }
}
