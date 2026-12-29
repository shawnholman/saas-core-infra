terraform {
  required_version = ">= 1.7.0"

  # Day-1 zero-friction local state. Once your project is bootstrapped, switch to
  # GCS remote state (create a versioned bucket, uncomment below, and run `terraform init -migrate-state`):
  # backend "gcs" {
  #   bucket = "my-gcp-project-tfstate"
  #   prefix = "my-app/infra"
  # }
  backend "local" {}

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.30"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 5.30"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "google" {
  project               = var.project_id
  region                = var.region
  user_project_override = true
  billing_project       = var.project_id
}

provider "google-beta" {
  project               = var.project_id
  region                = var.region
  user_project_override = true
  billing_project       = var.project_id
}

locals {
  active_envs = {
    staging = { tier = "nonprod" }
    prod    = { tier = "prod" }
  }
  has_ai_gateway = length(var.ai_gateway_url_by_env) > 0

  # Mount EXTERNAL_DATABASE_URL under container env var DATABASE_URL in serverless mode
  # without exposing EXTERNAL_DATABASE_URL or colliding with Cloud SQL's <APP>_DATABASE_URL_<ENV>.
  api_secret_env_vars_by_env = {
    for env_key in keys(local.active_envs) : env_key => merge(
      module.secrets.crypto_env_vars_by_env[env_key],
      module.secrets.tier_env_vars_by_env[env_key],
      module.secrets.shared_secret_env_vars,
      var.enable_cloud_sql ? {} : {
        DATABASE_URL = module.secrets.env_secret_vars_by_env[env_key]["EXTERNAL_DATABASE_URL"]
      },
    )
  }
}

# 1. Customer-Owned GCP Project Foundation (VPC, WIF Pool, Optional Cloud SQL)
#    Runs strictly inside YOUR GCP project with zero vendor remote-state access.
module "foundation" {
  source = "git::https://github.com/shawnholman/saas-core-infra.git//deploy/terraform/modules/saas_gcp_foundation?ref=infra-v0.13.0"

  project_id                   = var.project_id
  region                       = var.region
  github_owner                 = var.github_owner
  allowed_github_repositories  = [var.github_repository]
  enable_sdk_registries        = false
  enable_firebase_apis         = false
  enable_monthly_budget        = var.enable_monthly_budget
  monthly_budget_amount_usd    = var.monthly_budget_amount_usd
  alert_notification_email     = var.alert_notification_email
  enable_dockerhub_remote_repo = false
  nonprod_redis_mode           = "none"
  prod_redis_mode              = "none"

  # Cost tier selector:
  # - $0/mo Serverless: enable_cloud_sql = false (bring Neon / Supabase / external Postgres DATABASE_URL)
  # - ~$10/mo Starter:  enable_cloud_sql = true, db_tier = "db-f1-micro", db_max_connections = 50, db_disk_size_gb = 10, enable_db_pitr = false
  # - ~$55/mo Prod:     enable_cloud_sql = true, db_tier = "db-custom-1-3840", db_max_connections = 200, db_disk_size_gb = 20, enable_db_pitr = true
  enable_cloud_sql           = var.enable_cloud_sql
  launch_db_tier             = var.db_tier
  launch_db_max_connections  = var.db_max_connections
  db_disk_size_gb            = var.db_disk_size_gb
  db_disk_type               = var.db_disk_type
  enable_db_pitr             = var.enable_db_pitr
  enable_deletion_protection = var.enable_deletion_protection
}

# 2. Decoupled SaaS Core Platform Context (Public HTTPS ES256 JWKS — zero vendor state)
module "saas" {
  source = "git::https://github.com/shawnholman/saas-core-infra.git//deploy/terraform/modules/saas_gcp_context?ref=infra-v0.13.0"

  site_id                  = var.site_id
  envs                     = local.active_envs
  foundation_override      = module.foundation.foundation
  require_saascore_state   = false
  require_jwt_secrets      = false
  require_worker_secrets   = false
  require_identity_tenant  = false
  require_ai_gateway_url   = local.has_ai_gateway
  control_plane_url_by_env = var.control_plane_url_by_env
  ai_gateway_url_by_env    = var.ai_gateway_url_by_env
}

# 3. App-Owned Secrets in YOUR Secret Manager
#    Populate INTERNAL_WORKER_SHARED_SECRET (from SaaS Core Console / saas_issue_worker_secret)
#    and EXTERNAL_DATABASE_URL (when enable_cloud_sql = false; mounted into containers as DATABASE_URL)
#    after initial terraform apply. Keeping EXTERNAL_DATABASE_URL disjoint from Cloud SQL's
#    <APP>_DATABASE_URL_<ENV> secrets prevents Secret Manager ID collisions on tier upgrades.
module "secrets" {
  source = "git::https://github.com/shawnholman/saas-core-infra.git//deploy/terraform/modules/saas_gcp_secrets?ref=infra-v0.13.0"

  project_id     = module.saas.foundation.project_id
  app_name       = var.app_name
  envs           = local.active_envs
  crypto_secrets = ["APP_KEY"]
  tier_secrets   = ["INTERNAL_WORKER_SHARED_SECRET"]
  env_secrets    = var.enable_cloud_sql ? [] : ["EXTERNAL_DATABASE_URL"]
  shared_secrets = ["SENTRY_DSN"]
}

# 4. Cloud Run v2 Services, Migration Job, Keyless WIF Deployer & Optional $0/mo Custom Domains
module "app" {
  source = "git::https://github.com/shawnholman/saas-core-infra.git//deploy/terraform/modules/saas_gcp_app?ref=infra-v0.13.0"

  app_name                     = var.app_name
  site_id                      = var.site_id
  github_repository            = var.github_repository
  deploy_branch                = var.deploy_branch
  foundation                   = module.saas.foundation
  saas_context                 = module.saas.context
  db_connection_limit          = var.enable_cloud_sql ? var.app_db_connection_limit : 0
  grant_sdk_registry_reader    = false
  enable_pr_ci_sdk_reader      = false
  external_secret_dependencies = module.secrets.secret_version_ids

  environments = {
    staging = {
      tier            = "nonprod"
      db_name         = var.enable_cloud_sql ? "${replace(var.app_name, "-", "_")}_staging" : ""
      create_database = var.enable_cloud_sql
    }
    prod = {
      tier            = "prod"
      db_name         = var.enable_cloud_sql ? "${replace(var.app_name, "-", "_")}_prod" : ""
      create_database = var.enable_cloud_sql
    }
  }

  service_accounts = {
    api      = { display_name = "App API Runtime" }
    migrator = { display_name = "App Schema Migrator" }
  }

  services = {
    api = {
      service_account_key    = "api"
      image_key              = "api"
      public_invoker         = true
      cpu                    = "1"
      cpu_by_env             = { prod = "2" }
      memory                 = "512Mi"
      memory_by_env          = { prod = "1Gi" }
      cpu_idle               = true
      min_instances_by_env   = { staging = 0, prod = 0 }
      max_instances_by_env   = { staging = 2, prod = 4 }
      attach_vpc             = var.enable_cloud_sql
      inject_app_db_url      = var.enable_cloud_sql
      db_pool_per_instance   = var.enable_cloud_sql ? 3 : 0
      saas_auth              = "none"
      inject_saas_env        = true
      startup_probe_path     = "/api/health"
      liveness_probe_path    = "/api/health"
      domain_by_env          = var.domains_by_env
      secret_env_vars_by_env = local.api_secret_env_vars_by_env
    }
  }

  jobs = {
    migrate = {
      service_account_key      = "migrator"
      image_key                = "api"
      command                  = ["python", "-m", "backend.migrate"]
      attach_vpc               = var.enable_cloud_sql
      inject_migrator_db_url   = var.enable_cloud_sql
      inject_lockdown_role_arg = var.enable_cloud_sql
      db_pool_per_task         = var.enable_cloud_sql ? 1 : 0
      secret_env_vars_by_env = var.enable_cloud_sql ? {} : {
        for env_key in keys(local.active_envs) :
        env_key => {
          DATABASE_URL = module.secrets.env_secret_vars_by_env[env_key]["EXTERNAL_DATABASE_URL"]
        }
      }
    }
  }
}

# 5. Cloud Monitoring Uptime Checks, Cloud SQL Saturation & Error/Latency Alerts
module "monitoring" {
  source = "git::https://github.com/shawnholman/saas-core-infra.git//deploy/terraform/modules/saas_gcp_monitoring?ref=infra-v0.13.0"

  project_id               = module.saas.foundation.project_id
  region                   = module.saas.foundation.region
  app_name                 = var.app_name
  notification_channel_ids = module.saas.notification_channel_ids
  uptime_checks            = module.app.monitoring_targets.uptime_checks
  cloud_run_services       = module.app.monitoring_targets.cloud_run_services
  cloud_scheduler_jobs     = module.app.monitoring_targets.cloud_scheduler_jobs
  cloud_sql_instance_name  = module.saas.foundation.cloud_sql_instance_name
  db_max_connections       = module.saas.foundation.db_max_connections
}

# Optional: Automated GCP Cloud DNS Records (if your domain zone is hosted in Cloud DNS)
# Two-step Phase 2 apply required: Cloud Run populates `domain_mapping_records` only after
# the domain mapping is created (Terraform `for_each` keys must be known at plan time).
#   Step 1: Set `domains_by_env` in terraform.tfvars and run `terraform apply -target=module.app`
#           first so Cloud Run returns the authoritative `domain_mapping_records`.
#   Step 2: Uncomment `variable "cloud_dns_managed_zone"` in variables.tf, set it in
#           terraform.tfvars, uncomment the block below, and run `terraform apply`.
# Handles BOTH apex domains (A + AAAA records) and subdomains (CNAME) from Cloud Run domain mappings:
#
# locals {
#   cloud_dns_rrsets = {
#     for pair in flatten([
#       for map_key, entry in module.app.domain_mapping_records : [
#         for rtype in distinct([for r in entry.records : r.type]) : {
#           key     = "${map_key}-${rtype}"
#           name    = "${entry.domain}."
#           type    = rtype
#           rrdatas = [for r in entry.records : r.rrdata if r.type == rtype]
#         }
#       ]
#     ]) : pair.key => pair
#   }
# }
#
# resource "google_dns_record_set" "app_domains" {
#   for_each     = local.cloud_dns_rrsets
#   project      = var.project_id
#   managed_zone = var.cloud_dns_managed_zone
#   name         = each.value.name
#   type         = each.value.type
#   ttl          = 300
#   rrdatas      = each.value.rrdatas
# }
