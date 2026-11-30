variable "identity_config" {
  type = object({
    instance_arn      = string
    identity_store_id = string
    accounts          = map(string)
    users             = map(object({ given_name = string, family_name = string, email = string, environment = string }))
  })
  default = null
  validation {
    condition     = var.identity_config == null ? true : (toset(keys(var.identity_config.accounts)) == toset(["qa", "prod"]) && length(distinct(values(var.identity_config.accounts))) == 2 && alltrue([for id in values(var.identity_config.accounts) : can(regex("^[0-9]{12}$", id))]))
    error_message = "Provide distinct twelve-digit QA and production account IDs."
  }
}

module "environment_identity" {
  count             = var.identity_config == null ? 0 : 1
  source            = "./modules/environment-identity"
  instance_arn      = var.identity_config.instance_arn
  identity_store_id = var.identity_config.identity_store_id
  accounts          = var.identity_config.accounts
  users             = var.identity_config.users
}

output "identity_controls" { value = var.identity_config == null ? null : module.environment_identity[0].controls }

variable "search_role_arn" {
  type    = string
  default = null
  validation {
    condition     = var.search_role_arn == null ? true : can(regex("^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_/-]+$", var.search_role_arn))
    error_message = "Provide a dedicated workload IAM role ARN when enabling search."
  }
}
module "serverless_search" {
  count            = var.search_role_arn == null ? 0 : 1
  source           = "./modules/serverless-search"
  name             = "${substr(var.project, 0, 14)}-${var.environment}-${substr(sha256(var.project), 0, 6)}"
  vpc_id           = module.foundation.vpc_id
  subnet_ids       = module.foundation.data_subnet_ids
  app_subnet_cidrs = module.foundation.app_subnet_cidrs
  role_arn         = var.search_role_arn
}
output "search_controls" { value = var.search_role_arn == null ? null : module.serverless_search[0].controls }
