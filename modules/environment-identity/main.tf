terraform {
  required_providers { aws = { source = "hashicorp/aws" } }
}
variable "instance_arn" { type = string }
variable "identity_store_id" { type = string }
variable "accounts" {
  type = map(string)
  validation {
    condition     = toset(keys(var.accounts)) == toset(["qa", "prod"]) && length(distinct(values(var.accounts))) == 2 && alltrue([for id in values(var.accounts) : can(regex("^[0-9]{12}$", id))])
    error_message = "Provide distinct twelve-digit QA and production account IDs."
  }
}
variable "users" {
  type = map(object({ given_name = string, family_name = string, email = string, environment = string }))
  validation {
    condition     = length(var.users) > 0 && alltrue([for name, user in var.users : can(regex("^[a-z][a-z0-9.-]{2,40}$", name)) && contains(["qa", "prod"], user.environment) && can(regex("^[^@ ]+@[^@ ]+$", user.email))]) && length(distinct([for user in values(var.users) : lower(user.email)])) == length(var.users)
    error_message = "Use unique directory identities, valid email addresses and a single QA or production group per user."
  }
}

locals {
  read_actions = ["ec2:DescribeInstances", "ec2:DescribeTags", "eks:ListClusters", "eks:DescribeCluster", "cloudwatch:ListMetrics", "cloudwatch:GetMetricData"]
}

resource "aws_identitystore_group" "environment" {
  for_each          = var.accounts
  identity_store_id = var.identity_store_id
  display_name      = "fintech-${each.key}-readers"
  description       = "Read-only ${each.key} account access"
}

resource "aws_identitystore_user" "operator" {
  for_each          = var.users
  identity_store_id = var.identity_store_id
  user_name         = each.key
  display_name      = "${each.value.given_name} ${each.value.family_name}"
  name {
    given_name  = each.value.given_name
    family_name = each.value.family_name
  }
  emails {
    value   = each.value.email
    primary = true
    type    = "work"
  }
}

resource "aws_identitystore_group_membership" "operator" {
  for_each          = var.users
  identity_store_id = var.identity_store_id
  group_id          = aws_identitystore_group.environment[each.value.environment].group_id
  member_id         = aws_identitystore_user.operator[each.key].user_id
}

resource "aws_ssoadmin_permission_set" "environment" {
  for_each         = var.accounts
  instance_arn     = var.instance_arn
  name             = "FinTech-${each.key}-ReadOnly"
  description      = "Bounded read-only infrastructure visibility"
  session_duration = "PT1H"
}

resource "aws_ssoadmin_permission_set_inline_policy" "environment" {
  for_each           = var.accounts
  instance_arn       = var.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.environment[each.key].arn
  inline_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = local.read_actions, Resource = "*" }]
  })
}

resource "aws_ssoadmin_account_assignment" "environment" {
  for_each           = var.accounts
  instance_arn       = var.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.environment[each.key].arn
  principal_id       = aws_identitystore_group.environment[each.key].group_id
  principal_type     = "GROUP"
  target_id          = each.value
  target_type        = "AWS_ACCOUNT"
  depends_on         = [aws_ssoadmin_permission_set_inline_policy.environment]
}

output "controls" {
  value = {
    assignments = { for env, item in aws_ssoadmin_account_assignment.environment : env => { account = item.target_id, type = item.principal_type } }
    membership  = { for name, user in aws_identitystore_group_membership.operator : name => user.group_id }
    groups      = { for env, group in aws_identitystore_group.environment : env => group.group_id }
    actions     = { for env, policy in aws_ssoadmin_permission_set_inline_policy.environment : env => jsondecode(policy.inline_policy).Statement[0].Action }
    duration    = { for env, item in aws_ssoadmin_permission_set.environment : env => item.session_duration }
  }
}
