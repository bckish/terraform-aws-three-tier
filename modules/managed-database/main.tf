terraform {
  required_providers { aws = { source = "hashicorp/aws" } }
}
variable "name" { type = string }
variable "vpc_id" { type = string }
variable "data_subnet_ids" { type = list(string) }
variable "app_subnet_cidrs" { type = list(string) }

resource "aws_db_subnet_group" "private" {
  name       = "${var.name}-mysql"
  subnet_ids = var.data_subnet_ids
}

resource "aws_security_group" "database" {
  name        = "${var.name}-mysql"
  description = "MySQL access from private application subnets only"
  vpc_id      = var.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "mysql" {
  for_each          = toset(var.app_subnet_cidrs)
  security_group_id = aws_security_group.database.id
  cidr_ipv4         = each.value
  from_port         = 3306
  to_port           = 3306
  ip_protocol       = "tcp"
}

resource "aws_db_parameter_group" "tls" {
  name   = "${var.name}-mysql-tls"
  family = "mysql8.4"
  parameter {
    name  = "require_secure_transport"
    value = "1"
  }
}

resource "aws_db_instance" "mysql" {
  identifier                  = "${var.name}-mysql"
  engine                      = "mysql"
  engine_version              = "8.4"
  instance_class              = "db.t4g.small"
  allocated_storage           = 20
  storage_type                = "gp3"
  storage_encrypted           = true
  username                    = "labadmin"
  manage_master_user_password = true
  publicly_accessible         = false
  multi_az                    = true
  db_subnet_group_name        = aws_db_subnet_group.private.name
  vpc_security_group_ids      = [aws_security_group.database.id]
  parameter_group_name        = aws_db_parameter_group.tls.name
  backup_retention_period     = 7
  deletion_protection         = true
  skip_final_snapshot         = false
  final_snapshot_identifier   = "${var.name}-mysql-final"
  auto_minor_version_upgrade  = true
  copy_tags_to_snapshot       = true
}

output "controls" {
  value = {
    private             = !aws_db_instance.mysql.publicly_accessible
    encrypted           = aws_db_instance.mysql.storage_encrypted
    managed_credentials = aws_db_instance.mysql.manage_master_user_password
    multi_az            = aws_db_instance.mysql.multi_az
    retention           = aws_db_instance.mysql.backup_retention_period
    deletion_protection = aws_db_instance.mysql.deletion_protection
    ingress_cidrs       = [for rule in aws_vpc_security_group_ingress_rule.mysql : rule.cidr_ipv4]
    tls_parameter       = one(aws_db_parameter_group.tls.parameter).value
  }
}
