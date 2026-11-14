module "kms" {
  source          = "../modules/kms"
  name            = "guardian-tfstate"
  admin_role_arns = var.admin_role_arns
}

module "state" {
  source                  = "../modules/state-backend"
  bucket_name             = coalesce(var.bucket_name, "guardian-tfstate-${var.account_id}-${var.region}")
  kms_key_arn             = module.kms.key_arn
  history_admin_role_arns = var.admin_role_arns
}

output "bucket_name" {
  value = module.state.bucket_name
}

output "bucket_arn" {
  value = module.state.bucket_arn
}

output "kms_key_arn" {
  value = module.kms.key_arn
}

output "backend_config" {
  description = "Paste into each stack's envs/<env>/backend.tfbackend, with its own key."
  value       = <<-EOT
    bucket       = "${module.state.bucket_name}"
    region       = "${var.region}"
    kms_key_id   = "${module.kms.key_arn}"
    encrypt      = true
    use_lockfile = true
    key          = "<stack name>/terraform.tfstate"
  EOT
}
