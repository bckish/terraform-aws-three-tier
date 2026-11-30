mock_provider "aws" {}

variables {
  project            = "portfolio"
  environment        = "prod"
  vpc_cidr           = "10.42.0.0/16"
  availability_zones = ["eu-central-1a", "eu-central-1b"]
}

run "metadata_off" {
  command = plan
  assert {
    condition     = output.ml_metadata_controls == null
    error_message = "ML database must be explicitly enabled."
  }
}

run "metadata_private" {
  command = plan
  variables { enable_ml_metadata = true }
  assert {
    condition     = output.ml_metadata_controls.engine == "postgres" && output.ml_metadata_controls.name == "mlflow" && output.ml_metadata_controls.private && output.ml_metadata_controls.encrypted && output.ml_metadata_controls.managed_credentials
    error_message = "Use private encrypted PostgreSQL with managed credentials."
  }
  assert {
    condition     = output.ml_metadata_controls.multi_az && output.ml_metadata_controls.retention == 7 && output.ml_metadata_controls.deletion_protection && output.ml_metadata_controls.final_snapshot && output.ml_metadata_controls.tls == "1"
    error_message = "Require HA, recovery and TLS controls."
  }
  assert {
    condition     = length(output.ml_metadata_controls.ingress) == 2 && alltrue([for rule in output.ml_metadata_controls.ingress : rule.port == 5432 && contains(module.foundation.app_subnet_cidrs, rule.cidr)])
    error_message = "PostgreSQL traffic must originate only in the application tier."
  }
}
