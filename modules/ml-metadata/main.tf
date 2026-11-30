terraform {
  required_providers { aws = { source = "hashicorp/aws" } }
}

variable "name" { type = string }
variable "vpc_id" { type = string }
variable "data_subnet_ids" { type = list(string) }
variable "app_subnet_cidrs" { type = list(string) }

resource "aws_db_subnet_group" "metadata" {
  name       = "${var.name}-ml-metadata"
  subnet_ids = var.data_subnet_ids
}

resource "aws_security_group" "metadata" {
  name        = "${var.name}-ml-metadata"
  description = "PostgreSQL metadata access from private application subnets"
  vpc_id      = var.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "postgres" {
  for_each          = toset(var.app_subnet_cidrs)
  security_group_id = aws_security_group.metadata.id
  cidr_ipv4         = each.value
  from_port         = 5432
  to_port           = 5432
  ip_protocol       = "tcp"
}

resource "aws_db_parameter_group" "tls" {
  name   = "${var.name}-ml-metadata-tls"
  family = "postgres16"
  parameter {
    name         = "rds.force_ssl"
    value        = "1"
    apply_method = "immediate"
  }
}

resource "aws_db_instance" "metadata" {
  identifier                  = "${var.name}-ml-metadata"
  engine                      = "postgres"
  engine_version              = "16"
  db_name                     = "mlflow"
  instance_class              = "db.t4g.small"
  allocated_storage           = 20
  max_allocated_storage       = 100
  storage_type                = "gp3"
  storage_encrypted           = true
  username                    = "mladmin"
  manage_master_user_password = true
  publicly_accessible         = false
  multi_az                    = true
  db_subnet_group_name        = aws_db_subnet_group.metadata.name
  vpc_security_group_ids      = [aws_security_group.metadata.id]
  parameter_group_name        = aws_db_parameter_group.tls.name
  backup_retention_period     = 7
  deletion_protection         = true
  skip_final_snapshot         = false
  final_snapshot_identifier   = "${var.name}-ml-metadata-final"
  auto_minor_version_upgrade  = true
  copy_tags_to_snapshot       = true
}

output "controls" {
  value = {
    engine              = aws_db_instance.metadata.engine
    name                = aws_db_instance.metadata.db_name
    private             = !aws_db_instance.metadata.publicly_accessible
    encrypted           = aws_db_instance.metadata.storage_encrypted
    managed_credentials = aws_db_instance.metadata.manage_master_user_password
    multi_az            = aws_db_instance.metadata.multi_az
    retention           = aws_db_instance.metadata.backup_retention_period
    deletion_protection = aws_db_instance.metadata.deletion_protection
    final_snapshot      = !aws_db_instance.metadata.skip_final_snapshot
    ingress             = [for rule in aws_vpc_security_group_ingress_rule.postgres : { cidr = rule.cidr_ipv4, port = rule.from_port }]
    tls                 = one(aws_db_parameter_group.tls.parameter).value
  }
}
