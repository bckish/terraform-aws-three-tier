terraform {
  required_providers { aws = { source = "hashicorp/aws" } }
}
variable "name" { type = string }
variable "vpc_id" { type = string }
variable "data_subnet_ids" { type = list(string) }
variable "app_subnet_cidrs" { type = list(string) }

resource "aws_elasticache_subnet_group" "private" {
  name       = "${var.name}-valkey"
  subnet_ids = var.data_subnet_ids
}

resource "aws_security_group" "cache" {
  name        = "${var.name}-valkey"
  description = "Valkey TLS access from the private application tier"
  vpc_id      = var.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "cache" {
  for_each          = toset(var.app_subnet_cidrs)
  security_group_id = aws_security_group.cache.id
  cidr_ipv4         = each.value
  from_port         = 6379
  to_port           = 6379
  ip_protocol       = "tcp"
}

resource "aws_elasticache_user" "app" {
  user_id       = "${var.name}-cache-app"
  user_name     = "${var.name}-cache-app"
  engine        = "valkey"
  access_string = "on ~checkout:* -@all +get +set +del +expire +ttl +ping"
  authentication_mode { type = "iam" }
}

resource "aws_elasticache_user_group" "app" {
  user_group_id = "${var.name}-cache-users"
  engine        = "valkey"
  user_ids      = [aws_elasticache_user.app.user_id]
}

resource "aws_elasticache_replication_group" "cache" {
  replication_group_id       = "${var.name}-valkey"
  description                = "Private Valkey cache with IAM user authentication"
  engine                     = "valkey"
  engine_version             = "8.0"
  node_type                  = "cache.t4g.small"
  num_cache_clusters         = 2
  automatic_failover_enabled = true
  multi_az_enabled           = true
  at_rest_encryption_enabled = true
  transit_encryption_enabled = true
  transit_encryption_mode    = "required"
  port                       = 6379
  subnet_group_name          = aws_elasticache_subnet_group.private.name
  security_group_ids         = [aws_security_group.cache.id]
  user_group_ids             = [aws_elasticache_user_group.app.user_group_id]
  snapshot_retention_limit   = 2
}

output "controls" {
  value = {
    encrypted     = aws_elasticache_replication_group.cache.at_rest_encryption_enabled
    tls           = aws_elasticache_replication_group.cache.transit_encryption_enabled && aws_elasticache_replication_group.cache.transit_encryption_mode == "required"
    multi_az      = aws_elasticache_replication_group.cache.multi_az_enabled && aws_elasticache_replication_group.cache.automatic_failover_enabled
    iam           = one(aws_elasticache_user.app.authentication_mode).type == "iam"
    cache_acl     = aws_elasticache_user.app.access_string
    ingress_cidrs = [for rule in aws_vpc_security_group_ingress_rule.cache : rule.cidr_ipv4]
    ingress_ports = distinct([for rule in aws_vpc_security_group_ingress_rule.cache : rule.from_port])
  }
}
