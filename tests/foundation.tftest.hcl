mock_provider "aws" {}
variables {
  project            = "fintech-lab"
  environment        = "qa"
  vpc_cidr           = "10.42.0.0/16"
  availability_zones = ["eu-central-1a", "eu-central-1b"]
}
run "private_foundation" {
  command = plan
  assert {
    condition     = length(output.subnets) == 6 && alltrue([for subnet in values(output.subnets) : !subnet.public_ip]) && length(distinct([for subnet in values(output.subnets) : subnet.cidr])) == 6
    error_message = "Three tiers must have six distinct private subnets."
  }
  assert {
    condition     = output.storage_public_access_blocked && output.registry_tag_mutability == "IMMUTABLE" && output.tags.Environment == "qa"
    error_message = "Storage, image and environment controls are required."
  }
}
run "reject_single_zone" {
  command = plan
  variables { availability_zones = ["eu-central-1a", "eu-central-1a"] }
  expect_failures = [var.availability_zones]
}
run "reject_invalid_environment" {
  command = plan
  variables { environment = "other" }
  expect_failures = [var.environment]
}

run "cdn_disabled_by_default" {
  command = plan
  assert {
    condition     = output.frontend_cdn_controls == null
    error_message = "The optional CDN must not be enabled by default."
  }
}

run "private_frontend_cdn" {
  command = plan
  variables { enable_frontend_cdn = true }
  assert {
    condition     = output.frontend_cdn_controls.public_access_blocked && output.frontend_cdn_controls.signing == "always" && output.frontend_cdn_controls.viewer_protocol == "redirect-to-https"
    error_message = "Require private S3, signed origin access and HTTPS."
  }
  assert {
    condition     = output.frontend_cdn_controls.methods == toset(["GET", "HEAD"]) && output.frontend_cdn_controls.minimum_ttl == 0 && output.frontend_cdn_controls.default_ttl == 0
    error_message = "Static delivery must be read-only and allow no-cache HTML."
  }
}

run "database_disabled_by_default" {
  command = plan
  assert {
    condition     = output.managed_database_controls == null
    error_message = "Managed databases must be opt-in."
  }
}

run "private_managed_mysql" {
  command = plan
  variables { enable_managed_database = true }
  assert {
    condition     = output.managed_database_controls.private && output.managed_database_controls.encrypted && output.managed_database_controls.managed_credentials && output.managed_database_controls.multi_az
    error_message = "Require private, encrypted, multi-AZ database and managed credentials."
  }
  assert {
    condition     = output.managed_database_controls.retention == 7 && output.managed_database_controls.deletion_protection && output.managed_database_controls.tls_parameter == "1"
    error_message = "Require retention, deletion protection and TLS."
  }
  assert {
    condition     = toset(output.managed_database_controls.ingress_cidrs) == toset([for name, subnet in output.subnets : subnet.cidr if startswith(name, "app-")])
    error_message = "Only the application tier may reach MySQL."
  }
}

run "event_services_default_off" {
  command = plan
  assert {
    condition     = output.managed_valkey_controls == null && output.managed_msk_controls == null
    error_message = "The managed cache and streaming services must be opt-in."
  }
}

run "private_managed_valkey" {
  command = plan
  variables { enable_managed_valkey = true }
  assert {
    condition     = output.managed_valkey_controls.encrypted && output.managed_valkey_controls.tls && output.managed_valkey_controls.iam && output.managed_valkey_controls.multi_az
    error_message = "Valkey must require encryption, IAM authentication and failover."
  }
  assert {
    condition     = toset(output.managed_valkey_controls.ingress_cidrs) == toset([for name, subnet in output.subnets : subnet.cidr if startswith(name, "app-")]) && output.managed_valkey_controls.ingress_ports[0] == 6379 && startswith(output.managed_valkey_controls.cache_acl, "on ~checkout:* -@all")
    error_message = "Valkey access must be restricted to app CIDRs, TLS port and checkout keys."
  }
}

run "private_managed_msk" {
  command = plan
  variables { enable_managed_msk = true }
  assert {
    condition     = output.managed_msk_controls.private && output.managed_msk_controls.tls && output.managed_msk_controls.iam && output.managed_msk_controls.brokers == 2
    error_message = "Require private TLS IAM brokers across two zones."
  }
  assert {
    condition     = toset(output.managed_msk_controls.ingress_cidrs) == toset([for name, subnet in output.subnets : subnet.cidr if startswith(name, "app-")]) && output.managed_msk_controls.ingress_ports[0] == 9098
    error_message = "Only application tier IAM/TLS port access is permitted."
  }
}

run "compute_and_efs_default_off" {
  command = plan
  assert {
    condition     = output.private_compute_controls == null && output.managed_efs_controls == null
    error_message = "Private compute and EFS must be opt-in."
  }
}

run "private_qa_compute" {
  command = plan
  variables {
    enable_private_compute  = true
    compute_ami_id          = "ami-00000000000000001"
    compute_certificate_arn = "arn:aws:acm:eu-central-1:123456789012:certificate/00000000-0000-0000-0000-000000000001"
  }
  assert {
    condition     = output.private_compute_controls.internal && output.private_compute_controls.protocol == "HTTPS" && output.private_compute_controls.port == 443 && output.private_compute_controls.client_cidr == "10.42.0.0/16"
    error_message = "Require private HTTPS access scoped to the VPC."
  }
  assert {
    condition     = output.private_compute_controls.imds == "required" && output.private_compute_controls.public_ip == "false" && output.private_compute_controls.encrypted && output.private_compute_controls.app_port == 8080 && output.private_compute_controls.health_path == "/healthz"
    error_message = "Require IMDSv2, encrypted private instances and app health check."
  }
  assert {
    condition     = output.private_compute_controls.minimum == 1 && output.private_compute_controls.desired == 1 && output.private_compute_controls.maximum == 2
    error_message = "QA capacity must be bounded."
  }
}

run "private_prod_compute" {
  command = plan
  variables {
    environment             = "prod"
    enable_private_compute  = true
    compute_ami_id          = "ami-00000000000000001"
    compute_certificate_arn = "arn:aws:acm:eu-central-1:123456789012:certificate/00000000-0000-0000-0000-000000000001"
  }
  assert {
    condition     = output.private_compute_controls.minimum == 2 && output.private_compute_controls.desired == 2 && output.private_compute_controls.maximum == 3 && output.tags.Environment == "prod"
    error_message = "Production baseline must span two instances and remain bounded."
  }
}

run "private_efs" {
  command = plan
  variables {
    enable_managed_efs  = true
    efs_client_role_arn = "arn:aws:iam::123456789012:role/synthetic-lab-role"
  }
  assert {
    condition     = output.managed_efs_controls.encrypted && output.managed_efs_controls.mount_targets == 2 && output.managed_efs_controls.uid == 10001 && output.managed_efs_controls.path == "/checkout" && output.managed_efs_controls.permissions == "0750"
    error_message = "Require encrypted multi-AZ storage and scoped access point."
  }
  assert {
    condition     = toset(output.managed_efs_controls.ingress_cidrs) == toset([for name, subnet in output.subnets : subnet.cidr if startswith(name, "app-")]) && output.managed_efs_controls.ingress_ports[0] == 2049
    error_message = "NFS ingress must be scoped to the private application tier."
  }
}
