locals {
  is_prod = var.stage == "prod"
}

module "kms" {
  source = "../../modules/kms"
  name   = var.name
}

module "network" {
  source             = "../../modules/network"
  name               = var.name
  kms_key_arn        = module.kms.key_arn
  single_nat_gateway = var.throwaway
}

module "postgres" {
  source              = "../../modules/postgres"
  name                = var.name
  vpc_id              = module.network.vpc_id
  subnet_ids          = module.network.database_subnet_ids
  kms_key_arn         = module.kms.key_arn
  ca_bundle_pem       = file("${path.root}/${var.ca_bundle_file}")
  multi_az            = !var.throwaway
  deletion_protection = !var.throwaway
  skip_final_snapshot = var.throwaway
}

module "service" {
  source             = "../../modules/service"
  name               = var.name
  vpc_id             = module.network.vpc_id
  public_subnet_ids  = module.network.public_subnet_ids
  private_subnet_ids = module.network.private_subnet_ids
  kms_key_arn        = module.kms.key_arn
  image              = var.image
  certificate_arn    = var.certificate_arn

  environment = merge(var.environment, {
    GUARDIAN_HTTP_ADDR = "0.0.0.0:8080"
  })
  secrets = {
    GUARDIAN_DATABASE_URL = module.postgres.database_url_secret
  }
  ca_bundle                = module.postgres.ca_bundle
  extra_security_group_ids = [module.postgres.client_security_group_id]

  load_balancer_deletion_protection = !var.throwaway
  force_destroy_access_logs         = var.throwaway
  autoscaling                       = local.is_prod ? { min_capacity = 2, max_capacity = 6 } : null
  # The alarms are created after the service (they need its load balancer),
  # so they gate deployments only from the apply after the first one. Only the
  # 5xx rate: it treats missing data as fine, whereas no-healthy-targets
  # breaches while a first deployment is still starting.
  deployment_alarm_names = var.gate_deployments_on_alarms ? ["${var.name}-target-5xx-rate"] : []
}

module "alerting" {
  source                   = "../../modules/alerting"
  name                     = var.name
  kms_key_arn              = module.kms.key_arn
  slack                    = var.slack
  load_balancer_arn_suffix = module.service.load_balancer_arn_suffix
  target_group_arn_suffix  = module.service.target_group_arn_suffix
  cluster_name             = module.service.cluster_name
  service_name             = module.service.service_name
  log_group_name           = module.service.log_group_name
  db_instance_identifier   = module.postgres.instance_identifier
}

module "deploy_role" {
  count             = var.github == null ? 0 : 1
  source            = "../../modules/github-oidc"
  create_provider   = var.github.create_provider
  role_name         = "${var.name}-deploy"
  repository        = var.github.repository
  environment       = var.github.environment
  workflow_path     = var.github.workflow_path
  workflow_refs     = var.github.workflow_refs
  state_bucket_arn  = var.github.state_bucket_arn
  state_key_prefix  = "${var.name}/"
  state_kms_key_arn = var.github.state_kms_key
  policy_arns       = var.github.policy_arns
}

output "load_balancer_dns_name" {
  value = module.service.load_balancer_dns_name
}

output "alarm_topic_arn" {
  value = module.alerting.topic_arn
}

output "deploy_role_arn" {
  value = one(module.deploy_role[*].role_arn)
}
