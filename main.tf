terraform {
  required_version = ">= 1.7.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.49" }
  }
}

provider "aws" { region = var.region }
variable "region" {
  type    = string
  default = "eu-central-1"
}
variable "project" {
  type = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,24}$", var.project))
    error_message = "Use a lowercase project slug of 3–25 characters."
  }
}
variable "environment" {
  type = string
  validation {
    condition     = contains(["dev", "qa", "prod"], var.environment)
    error_message = "Choose dev, qa or prod."
  }
}
variable "vpc_cidr" {
  type = string
  validation {
    condition     = can(cidrsubnet(var.vpc_cidr, 8, 5)) && can(regex("^[0-9.]+/16$", var.vpc_cidr))
    error_message = "Provide a valid IPv4 /16 CIDR."
  }
}
variable "availability_zones" {
  type = list(string)
  validation {
    condition     = length(var.availability_zones) == 2 && length(distinct(var.availability_zones)) == 2
    error_message = "Provide two distinct availability zones."
  }
}

module "foundation" {
  source      = "./modules/foundation"
  name        = "${var.project}-${var.environment}"
  environment = var.environment
  cidr        = var.vpc_cidr
  zones       = var.availability_zones
}

variable "enable_frontend_cdn" {
  type    = bool
  default = false
}

module "frontend_cdn" {
  count  = var.enable_frontend_cdn ? 1 : 0
  source = "./modules/frontend-cdn"
  name   = "${var.project}-${var.environment}"
}

output "frontend_cdn_controls" { value = var.enable_frontend_cdn ? module.frontend_cdn[0].controls : null }

variable "enable_managed_database" {
  type    = bool
  default = false
}

module "managed_database" {
  count            = var.enable_managed_database ? 1 : 0
  source           = "./modules/managed-database"
  name             = "${var.project}-${var.environment}"
  vpc_id           = module.foundation.vpc_id
  data_subnet_ids  = module.foundation.data_subnet_ids
  app_subnet_cidrs = module.foundation.app_subnet_cidrs
}

output "managed_database_controls" { value = var.enable_managed_database ? module.managed_database[0].controls : null }

variable "enable_ml_metadata" {
  description = "Explicit opt-in for a dedicated PostgreSQL metadata database; never enabled by default."
  type        = bool
  default     = false
}

module "ml_metadata" {
  count            = var.enable_ml_metadata ? 1 : 0
  source           = "./modules/ml-metadata"
  name             = "${var.project}-${var.environment}"
  vpc_id           = module.foundation.vpc_id
  data_subnet_ids  = module.foundation.data_subnet_ids
  app_subnet_cidrs = module.foundation.app_subnet_cidrs
}

output "ml_metadata_controls" { value = var.enable_ml_metadata ? module.ml_metadata[0].controls : null }

variable "enable_managed_valkey" {
  type    = bool
  default = false
}

variable "enable_managed_msk" {
  type    = bool
  default = false
}

module "managed_valkey" {
  count            = var.enable_managed_valkey ? 1 : 0
  source           = "./modules/managed-valkey"
  name             = "${var.project}-${var.environment}"
  vpc_id           = module.foundation.vpc_id
  data_subnet_ids  = module.foundation.data_subnet_ids
  app_subnet_cidrs = module.foundation.app_subnet_cidrs
}

module "managed_msk" {
  count            = var.enable_managed_msk ? 1 : 0
  source           = "./modules/managed-msk"
  name             = "${var.project}-${var.environment}"
  vpc_id           = module.foundation.vpc_id
  data_subnet_ids  = module.foundation.data_subnet_ids
  app_subnet_cidrs = module.foundation.app_subnet_cidrs
}

output "managed_valkey_controls" {
  value     = var.enable_managed_valkey ? module.managed_valkey[0].controls : null
  sensitive = true
}
output "managed_msk_controls" { value = var.enable_managed_msk ? module.managed_msk[0].controls : null }

variable "enable_private_compute" {
  type    = bool
  default = false
}

variable "compute_ami_id" {
  type    = string
  default = null
  validation {
    condition     = var.compute_ami_id == null ? true : can(regex("^ami-[0-9a-f]{17}$", var.compute_ami_id))
    error_message = "Supply an approved regional AMI ID when enabling private compute."
  }
}

variable "compute_certificate_arn" {
  type    = string
  default = null
  validation {
    condition     = var.compute_certificate_arn == null ? true : can(regex("^arn:aws:acm:[a-z0-9-]+:[0-9]{12}:certificate/[0-9a-f-]{36}$", var.compute_certificate_arn))
    error_message = "Supply an approved ACM certificate ARN when enabling private compute."
  }
}

module "private_compute" {
  count           = var.enable_private_compute ? 1 : 0
  source          = "./modules/private-compute"
  name            = "${var.project}-${var.environment}"
  environment     = var.environment
  vpc_id          = module.foundation.vpc_id
  vpc_cidr        = var.vpc_cidr
  web_subnet_ids  = module.foundation.web_subnet_ids
  app_subnet_ids  = module.foundation.app_subnet_ids
  ami_id          = var.compute_ami_id
  certificate_arn = var.compute_certificate_arn
}

variable "enable_managed_efs" {
  type    = bool
  default = false
}

variable "efs_client_role_arn" {
  type    = string
  default = null
  validation {
    condition     = var.efs_client_role_arn == null ? true : can(regex("^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_/-]+$", var.efs_client_role_arn))
    error_message = "Supply an approved IAM role ARN when enabling EFS."
  }
}

module "managed_efs" {
  count            = var.enable_managed_efs ? 1 : 0
  source           = "./modules/managed-efs"
  name             = "${var.project}-${var.environment}"
  vpc_id           = module.foundation.vpc_id
  data_subnet_ids  = module.foundation.data_subnet_ids
  app_subnet_cidrs = module.foundation.app_subnet_cidrs
  client_role_arn  = var.efs_client_role_arn
}

output "private_compute_controls" { value = var.enable_private_compute ? module.private_compute[0].controls : null }
output "managed_efs_controls" { value = var.enable_managed_efs ? module.managed_efs[0].controls : null }

output "subnets" { value = module.foundation.subnets }
output "storage_public_access_blocked" { value = module.foundation.storage_public_access_blocked }
output "registry_tag_mutability" { value = module.foundation.registry_tag_mutability }
output "tags" { value = module.foundation.tags }
