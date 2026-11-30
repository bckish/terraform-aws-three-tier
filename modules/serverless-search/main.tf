terraform {
  required_providers { aws = { source = "hashicorp/aws" } }
}
variable "name" { type = string }
variable "vpc_id" { type = string }
variable "subnet_ids" { type = list(string) }
variable "app_subnet_cidrs" { type = list(string) }
variable "role_arn" {
  type     = string
  nullable = false
  validation {
    condition     = can(regex("^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_/-]+$", var.role_arn))
    error_message = "Provide a dedicated workload IAM role ARN."
  }
}

resource "aws_security_group" "endpoint" {
  name        = "${var.name}-search-endpoint"
  description = "HTTPS to OpenSearch Serverless from application subnets"
  vpc_id      = var.vpc_id
}
resource "aws_vpc_security_group_ingress_rule" "https" {
  for_each          = toset(var.app_subnet_cidrs)
  security_group_id = aws_security_group.endpoint.id
  cidr_ipv4         = each.value
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}
resource "aws_opensearchserverless_vpc_endpoint" "private" {
  name               = "${var.name}-vpce"
  vpc_id             = var.vpc_id
  subnet_ids         = var.subnet_ids
  security_group_ids = [aws_security_group.endpoint.id]
}
resource "aws_opensearchserverless_security_policy" "encryption" {
  name = "${var.name}-enc"
  type = "encryption"
  policy = jsonencode({
    Rules       = [{ ResourceType = "collection", Resource = ["collection/${var.name}"] }]
    AWSOwnedKey = true
  })
}
resource "aws_opensearchserverless_security_policy" "network" {
  name = "${var.name}-net"
  type = "network"
  policy = jsonencode([{
    Rules           = [{ ResourceType = "collection", Resource = ["collection/${var.name}"] }]
    AllowFromPublic = false
    SourceVPCEs     = [aws_opensearchserverless_vpc_endpoint.private.id]
  }])
}
resource "aws_opensearchserverless_access_policy" "writer" {
  name = "${var.name}-data"
  type = "data"
  policy = jsonencode([{
    Principal = [var.role_arn]
    Rules = [
      { ResourceType = "collection", Resource = ["collection/${var.name}"], Permission = ["aoss:DescribeCollectionItems"] },
      { ResourceType = "index", Resource = ["index/${var.name}/checkout-*"], Permission = ["aoss:CreateIndex", "aoss:DescribeIndex", "aoss:ReadDocument", "aoss:WriteDocument"] }
    ]
  }])
}
resource "aws_opensearchserverless_collection" "private" {
  name             = var.name
  type             = "SEARCH"
  standby_replicas = "ENABLED"
  depends_on       = [aws_opensearchserverless_security_policy.encryption, aws_opensearchserverless_security_policy.network, aws_opensearchserverless_access_policy.writer]
}
output "controls" {
  value = {
    name          = aws_opensearchserverless_collection.private.name
    standby       = aws_opensearchserverless_collection.private.standby_replicas
    encryption    = jsondecode(aws_opensearchserverless_security_policy.encryption.policy)
    network       = aws_opensearchserverless_security_policy.network.policy
    access        = jsondecode(aws_opensearchserverless_access_policy.writer.policy)
    ingress_cidrs = [for rule in aws_vpc_security_group_ingress_rule.https : rule.cidr_ipv4]
    ingress_ports = distinct([for rule in aws_vpc_security_group_ingress_rule.https : rule.from_port])
  }
}
