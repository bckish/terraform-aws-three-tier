terraform {
  required_providers { aws = { source = "hashicorp/aws" } }
}
variable "name" { type = string }
variable "vpc_id" { type = string }
variable "data_subnet_ids" { type = list(string) }
variable "app_subnet_cidrs" { type = list(string) }

resource "aws_security_group" "broker" {
  name        = "${var.name}-msk"
  description = "MSK IAM/TLS access from private application tier"
  vpc_id      = var.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "broker" {
  for_each          = toset(var.app_subnet_cidrs)
  security_group_id = aws_security_group.broker.id
  cidr_ipv4         = each.value
  from_port         = 9098
  to_port           = 9098
  ip_protocol       = "tcp"
}

resource "aws_msk_cluster" "broker" {
  cluster_name           = "${var.name}-msk"
  kafka_version          = "3.8.x"
  number_of_broker_nodes = 2
  broker_node_group_info {
    instance_type   = "kafka.m7g.large"
    client_subnets  = var.data_subnet_ids
    security_groups = [aws_security_group.broker.id]
    storage_info {
      ebs_storage_info { volume_size = 100 }
    }
    connectivity_info {
      public_access { type = "DISABLED" }
    }
  }
  encryption_info {
    encryption_in_transit {
      client_broker = "TLS"
      in_cluster    = true
    }
  }
  client_authentication {
    unauthenticated = false
    sasl { iam = true }
  }
}

output "controls" {
  value = {
    private       = one(one(one(aws_msk_cluster.broker.broker_node_group_info).connectivity_info).public_access).type == "DISABLED"
    tls           = one(one(aws_msk_cluster.broker.encryption_info).encryption_in_transit).client_broker == "TLS" && one(one(aws_msk_cluster.broker.encryption_info).encryption_in_transit).in_cluster
    iam           = one(one(aws_msk_cluster.broker.client_authentication).sasl).iam && !one(aws_msk_cluster.broker.client_authentication).unauthenticated
    brokers       = aws_msk_cluster.broker.number_of_broker_nodes
    ingress_cidrs = [for rule in aws_vpc_security_group_ingress_rule.broker : rule.cidr_ipv4]
    ingress_ports = distinct([for rule in aws_vpc_security_group_ingress_rule.broker : rule.from_port])
  }
}
