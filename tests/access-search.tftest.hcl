mock_provider "aws" {
  override_during = plan
  mock_resource "aws_opensearchserverless_vpc_endpoint" {
    defaults = { id = "vpce-0123456789abcdef0" }
  }
}
override_resource {
  target          = module.environment_identity[0].aws_identitystore_group.environment["qa"]
  override_during = plan
  values          = { group_id = "11111111-1111-4111-8111-111111111111" }
}
override_resource {
  target          = module.environment_identity[0].aws_identitystore_group.environment["prod"]
  override_during = plan
  values          = { group_id = "22222222-2222-4222-8222-222222222222" }
}
variables {
  project            = "fintech-lab"
  environment        = "qa"
  vpc_cidr           = "10.42.0.0/16"
  availability_zones = ["eu-central-1a", "eu-central-1b"]
}
run "default_off" {
  command = plan
  assert {
    condition     = output.identity_controls == null && output.search_controls == null
    error_message = "Both identity and search modules must be opt-in."
  }
}
run "environment_identity" {
  command = plan
  variables {
    identity_config = {
      instance_arn      = "arn:aws:sso:::instance/ssoins-0123456789abcdef"
      identity_store_id = "d-0123456789"
      accounts          = { qa = "111111111111", prod = "222222222222" }
      users = {
        qa-reader   = { given_name = "QA", family_name = "Fixture", email = "qa@example.invalid", environment = "qa" }
        prod-reader = { given_name = "Prod", family_name = "Fixture", email = "prod@example.invalid", environment = "prod" }
      }
    }
  }
  assert {
    condition     = output.identity_controls.assignments.qa.account == "111111111111" && output.identity_controls.assignments.prod.account == "222222222222" && alltrue([for item in values(output.identity_controls.assignments) : item.type == "GROUP"])
    error_message = "Assign separate account groups rather than permanent IAM access keys."
  }
  assert {
    condition     = output.identity_controls.membership["qa-reader"] == output.identity_controls.groups.qa && output.identity_controls.membership["prod-reader"] == output.identity_controls.groups.prod && output.identity_controls.groups.qa != output.identity_controls.groups.prod && alltrue([for duration in values(output.identity_controls.duration) : duration == "PT1H"])
    error_message = "Each user must be in exactly one environment group with bounded sessions."
  }
  assert {
    condition     = alltrue([for actions in values(output.identity_controls.actions) : length(actions) == 6 && alltrue([for action in actions : can(regex(":(Describe|List|Get)", action))])])
    error_message = "Only the enumerated read operations are allowed."
  }
}
run "reject_shared_account" {
  command = plan
  variables {
    identity_config = {
      instance_arn      = "arn:aws:sso:::instance/ssoins-0123456789abcdef"
      identity_store_id = "d-0123456789"
      accounts          = { qa = "111111111111", prod = "111111111111" }
      users             = { qa-reader = { given_name = "QA", family_name = "Fixture", email = "qa@example.invalid", environment = "qa" } }
    }
  }
  expect_failures = [var.identity_config]
}
run "reject_unscoped_search_principal" {
  command = plan
  variables { search_role_arn = "*" }
  expect_failures = [var.search_role_arn]
}
run "private_serverless_search" {
  command = plan
  variables { search_role_arn = "arn:aws:iam::111111111111:role/checkout-qa" }
  assert {
    condition     = output.search_controls.standby == "ENABLED" && output.search_controls.encryption.AWSOwnedKey && !jsondecode(output.search_controls.network)[0].AllowFromPublic && jsondecode(output.search_controls.network)[0].SourceVPCEs == ["vpce-0123456789abcdef0"]
    error_message = "Require redundancy, encryption and a private endpoint."
  }
  assert {
    condition     = output.search_controls.access[0].Principal == ["arn:aws:iam::111111111111:role/checkout-qa"] && output.search_controls.access[0].Rules[1].Resource == ["index/${output.search_controls.name}/checkout-*"] && !contains(output.search_controls.access[0].Rules[1].Permission, "aoss:DeleteIndex")
    error_message = "Restrict data permissions to a specific role and checkout index pattern."
  }
  assert {
    condition     = toset(output.search_controls.ingress_ports) == toset([443]) && toset(output.search_controls.ingress_cidrs) == toset([for name, subnet in output.subnets : subnet.cidr if startswith(name, "app-")])
    error_message = "Require HTTPS from app subnets only."
  }
}
