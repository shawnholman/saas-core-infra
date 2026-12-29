data "google_project" "current" {
  project_id = var.project_id
  depends_on = [google_project_service.apis]
}

locals {
  base_apis = toset([
    "cloudresourcemanager.googleapis.com",
    "run.googleapis.com",
    "artifactregistry.googleapis.com",
    "compute.googleapis.com",
    "secretmanager.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "sts.googleapis.com",
    "cloudscheduler.googleapis.com",
    "storage.googleapis.com",
    "monitoring.googleapis.com",
  ])

  enable_nonprod_redis          = var.nonprod_redis_mode != "none" && length(var.nonprod_redis_clients) > 0
  enable_prod_redis             = var.prod_redis_mode != "none" && length(var.prod_redis_clients) > 0
  enable_private_service_access = var.enable_cloud_sql || (local.enable_nonprod_redis && var.nonprod_redis_mode == "memorystore") || (local.enable_prod_redis && var.prod_redis_mode == "memorystore")
  enable_dockerhub_cache_repo   = var.enable_dockerhub_remote_repo || (local.enable_nonprod_redis && var.nonprod_redis_mode == "self_hosted") || (local.enable_prod_redis && var.prod_redis_mode == "self_hosted")

  firebase_apis        = var.enable_firebase_apis ? toset(["identitytoolkit.googleapis.com", "fcm.googleapis.com"]) : toset([])
  billing_apis         = var.enable_monthly_budget ? toset(["cloudbilling.googleapis.com", "billingbudgets.googleapis.com"]) : toset([])
  cloud_sql_apis       = var.enable_cloud_sql ? toset(["sqladmin.googleapis.com"]) : toset([])
  private_service_apis = local.enable_private_service_access ? toset(["servicenetworking.googleapis.com"]) : toset([])
  nonprod_redis_apis   = local.enable_nonprod_redis && var.nonprod_redis_mode == "memorystore" ? toset(["redis.googleapis.com"]) : toset([])
  prod_redis_apis      = local.enable_prod_redis && var.prod_redis_mode == "memorystore" ? toset(["redis.googleapis.com"]) : toset([])

  required_apis = setunion(
    local.base_apis,
    local.firebase_apis,
    local.billing_apis,
    local.cloud_sql_apis,
    local.private_service_apis,
    local.nonprod_redis_apis,
    local.prod_redis_apis,
    var.extra_apis,
  )

  db_max_connections   = var.enable_cloud_sql ? (var.high_availability_mode ? var.ha_db_max_connections : var.launch_db_max_connections) : 0
  composer_bucket_name = trimspace(var.composer_bucket_name) != "" ? trimspace(var.composer_bucket_name) : "${var.project_id}-composer-repo"

  wif_repo_allowlist_expr = length(var.allowed_github_repositories) > 0 ? (
    " && assertion.repository.lowerAscii() in [${join(", ", [for r in var.allowed_github_repositories : "'${lower(r)}'"])}]"
  ) : ""

  wif_attribute_condition = "assertion.repository_owner.lowerAscii() == '${lower(var.github_owner)}'${local.wif_repo_allowlist_expr}"

  resolved_billing_account_id = trimspace(var.billing_account_id) != "" ? trimspace(var.billing_account_id) : (
    data.google_project.current.billing_account != null ? trimspace(data.google_project.current.billing_account) : ""
  )
  alert_channel_id = length(google_monitoring_notification_channel.alert_email) > 0 ? google_monitoring_notification_channel.alert_email[0].name : null
}

# ==============================================================================
# 1. Required GCP Project APIs
# ==============================================================================
resource "google_project_service" "apis" {
  for_each           = local.required_apis
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

# Materialize the Cloud Scheduler and Cloud Run service agents deterministically
# on fresh projects before downstream apps attach Direct VPC Egress or bind
# roles/iam.serviceAccountTokenCreator on scheduler SAs.
resource "google_project_service_identity" "cloudscheduler" {
  provider   = google-beta
  project    = var.project_id
  service    = "cloudscheduler.googleapis.com"
  depends_on = [google_project_service.apis]
}

resource "google_project_service_identity" "cloudrun" {
  provider   = google-beta
  project    = var.project_id
  service    = "run.googleapis.com"
  depends_on = [google_project_service.apis]
}

# ==============================================================================
# 2. Shared VPC, Private Service Access & Direct VPC Egress ($0/mo fixed cost)
# ==============================================================================
resource "google_compute_network" "shared_vpc" {
  project                 = var.project_id
  name                    = var.vpc_name
  auto_create_subnetworks = false
  depends_on              = [google_project_service.apis]
}

moved {
  from = google_compute_global_address.private_ip_alloc
  to   = google_compute_global_address.private_ip_alloc[0]
}

resource "google_compute_global_address" "private_ip_alloc" {
  count         = local.enable_private_service_access ? 1 : 0
  project       = var.project_id
  name          = var.private_ip_alloc_name
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  address       = var.private_ip_address
  prefix_length = var.private_ip_prefix_length
  network       = google_compute_network.shared_vpc.id
}

moved {
  from = google_service_networking_connection.private_vpc_connection
  to   = google_service_networking_connection.private_vpc_connection[0]
}

resource "google_service_networking_connection" "private_vpc_connection" {
  count                   = local.enable_private_service_access ? 1 : 0
  network                 = google_compute_network.shared_vpc.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.private_ip_alloc[0].name]
}

resource "google_compute_subnetwork" "cloud_run_direct_egress" {
  project                  = var.project_id
  name                     = var.direct_egress_subnet_name
  region                   = var.region
  network                  = google_compute_network.shared_vpc.id
  ip_cidr_range            = var.direct_egress_cidr
  private_ip_google_access = true
}

# ==============================================================================
# 3. Shared Cloud SQL PostgreSQL 16 (Private IP Only, Daily Backups + Optional PITR)
# ==============================================================================
moved {
  from = google_sql_database_instance.shared_postgres
  to   = google_sql_database_instance.shared_postgres[0]
}

resource "google_sql_database_instance" "shared_postgres" {
  count               = var.enable_cloud_sql ? 1 : 0
  project             = var.project_id
  name                = var.cloud_sql_instance_name
  database_version    = "POSTGRES_16"
  region              = var.region
  deletion_protection = var.enable_deletion_protection

  settings {
    tier              = var.high_availability_mode ? var.ha_db_tier : var.launch_db_tier
    edition           = "ENTERPRISE"
    availability_type = var.high_availability_mode ? "REGIONAL" : "ZONAL"
    disk_size         = var.db_disk_size_gb
    disk_type         = var.db_disk_type
    disk_autoresize   = true

    ip_configuration {
      ipv4_enabled                                  = false
      private_network                               = google_compute_network.shared_vpc.id
      ssl_mode                                      = "ENCRYPTED_ONLY"
      enable_private_path_for_google_cloud_services = true
    }

    backup_configuration {
      enabled                        = true
      start_time                     = "06:00"
      point_in_time_recovery_enabled = var.enable_db_pitr
      transaction_log_retention_days = var.enable_db_pitr ? 7 : null
    }

    database_flags {
      name  = "max_connections"
      value = tostring(local.db_max_connections)
    }
  }

  lifecycle {
    precondition {
      condition     = !var.high_availability_mode || var.enable_db_pitr
      error_message = "Cloud SQL PostgreSQL Regional HA (high_availability_mode = true) requires enable_db_pitr = true."
    }
  }

  depends_on = [google_service_networking_connection.private_vpc_connection]
}

resource "google_sql_database" "preprovisioned_databases" {
  for_each        = var.enable_cloud_sql ? var.preprovisioned_databases : toset([])
  project         = var.project_id
  name            = each.value
  instance        = google_sql_database_instance.shared_postgres[0].name
  deletion_policy = "ABANDON"
}

# ==============================================================================
# 4. Shared GitHub Actions Keyless Workload Identity Federation (WIF)
# ==============================================================================
resource "google_iam_workload_identity_pool" "github_pool" {
  project                   = var.project_id
  workload_identity_pool_id = var.wif_pool_id
  display_name              = "GitHub Actions OIDC Pool"
  description               = "Keyless OIDC authentication pool for GitHub Actions CI/CD across SaaS platform repositories"
  depends_on                = [google_project_service.apis]
}

resource "google_iam_workload_identity_pool_provider" "github_provider" {
  project                            = var.project_id
  workload_identity_pool_id          = google_iam_workload_identity_pool.github_pool.workload_identity_pool_id
  workload_identity_pool_provider_id = var.wif_provider_id
  display_name                       = "GitHub OIDC Provider"

  attribute_mapping = {
    "google.subject"                   = "assertion.sub"
    "attribute.actor"                  = "assertion.actor"
    "attribute.ref"                    = "assertion.ref"
    "attribute.repository"             = "assertion.repository"
    "attribute.repository_ref"         = "assertion.repository + ':' + assertion.ref"
    "attribute.repository_owner"       = "assertion.repository_owner"
    "attribute.release_tag_repo"       = "assertion.ref.startsWith('refs/tags/v') ? assertion.repository : ''"
    "attribute.repository_lower"       = "assertion.repository.lowerAscii()"
    "attribute.repository_ref_lower"   = "assertion.repository.lowerAscii() + ':' + assertion.ref"
    "attribute.release_tag_repo_lower" = "assertion.ref.startsWith('refs/tags/v') ? assertion.repository.lowerAscii() : ''"
  }

  attribute_condition = local.wif_attribute_condition

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

# ==============================================================================
# 5. Versioned SDK Package Registries (Artifact Registry Python & npm + GCS Composer)
# ==============================================================================
moved {
  from = google_artifact_registry_repository.sdk_python
  to   = google_artifact_registry_repository.sdk_python[0]
}

resource "google_artifact_registry_repository" "sdk_python" {
  count         = var.enable_sdk_registries ? 1 : 0
  project       = var.project_id
  location      = var.region
  repository_id = var.python_sdk_repo_id
  description   = "Versioned Python SDK wheels (keyless WIF Artifact Registry)"
  format        = "PYTHON"
  depends_on    = [google_project_service.apis]
}

moved {
  from = google_artifact_registry_repository.sdk_npm
  to   = google_artifact_registry_repository.sdk_npm[0]
}

resource "google_artifact_registry_repository" "sdk_npm" {
  count         = var.enable_sdk_registries ? 1 : 0
  project       = var.project_id
  location      = var.region
  repository_id = var.npm_sdk_repo_id
  description   = "Versioned Angular APF SDK packages (keyless WIF Artifact Registry)"
  format        = "NPM"
  depends_on    = [google_project_service.apis]
}

resource "google_artifact_registry_repository" "dockerhub_remote" {
  count         = local.enable_dockerhub_cache_repo ? 1 : 0
  project       = var.project_id
  location      = var.region
  repository_id = var.dockerhub_remote_repo_id
  description   = "Private Google Access Docker Hub remote cache for infrastructure containers (e.g. Redis 7.2)"
  format        = "DOCKER"
  mode          = "REMOTE_REPOSITORY"

  remote_repository_config {
    description = "Upstream Docker Hub proxy cache"
    docker_repository {
      public_repository = "DOCKER_HUB"
    }
  }

  depends_on = [google_project_service.apis]
}

moved {
  from = google_storage_bucket.composer_repo
  to   = google_storage_bucket.composer_repo[0]
}

resource "google_storage_bucket" "composer_repo" {
  count                       = var.enable_sdk_registries ? 1 : 0
  project                     = var.project_id
  name                        = local.composer_bucket_name
  location                    = var.region
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = true
  }

  lifecycle_rule {
    action {
      type = "Delete"
    }
    condition {
      days_since_noncurrent_time = 30
      with_state                 = "ARCHIVED"
    }
  }

  lifecycle_rule {
    action {
      type = "Delete"
    }
    condition {
      num_newer_versions = 10
      with_state         = "ARCHIVED"
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_artifact_registry_repository_iam_member" "sdk_python_publishers" {
  for_each   = var.enable_sdk_registries ? var.sdk_publisher_service_account_emails : toset([])
  project    = var.project_id
  location   = google_artifact_registry_repository.sdk_python[0].location
  repository = google_artifact_registry_repository.sdk_python[0].name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${each.value}"
}

resource "google_artifact_registry_repository_iam_member" "sdk_npm_publishers" {
  for_each   = var.enable_sdk_registries ? var.sdk_publisher_service_account_emails : toset([])
  project    = var.project_id
  location   = google_artifact_registry_repository.sdk_npm[0].location
  repository = google_artifact_registry_repository.sdk_npm[0].name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${each.value}"
}

resource "google_storage_bucket_iam_member" "composer_repo_publishers" {
  for_each = var.enable_sdk_registries ? var.sdk_publisher_service_account_emails : toset([])
  bucket   = google_storage_bucket.composer_repo[0].name
  role     = "roles/storage.objectAdmin"
  member   = "serviceAccount:${each.value}"
}

# ==============================================================================
# 6. Shared Alert Notification Channel & Monthly Billing Budget Cap
# ==============================================================================
resource "google_monitoring_notification_channel" "alert_email" {
  count        = trimspace(var.alert_notification_email) != "" ? 1 : 0
  project      = var.project_id
  display_name = "Shared Platform Operations Email (${trimspace(var.alert_notification_email)})"
  type         = "email"

  labels = {
    email_address = trimspace(var.alert_notification_email)
  }

  depends_on = [google_project_service.apis]
}

resource "google_billing_budget" "monthly_cap" {
  count           = var.enable_monthly_budget && var.monthly_budget_amount_usd > 0 ? 1 : 0
  billing_account = local.resolved_billing_account_id
  display_name    = substr(format("%s Monthly Cost Cap ($%s/mo)", var.project_id, tostring(var.monthly_budget_amount_usd)), 0, 60)

  budget_filter {
    projects        = ["projects/${data.google_project.current.number}"]
    calendar_period = "MONTH"
  }

  amount {
    specified_amount {
      currency_code = "USD"
      units         = tostring(var.monthly_budget_amount_usd)
    }
  }

  dynamic "threshold_rules" {
    for_each = var.budget_alert_thresholds
    content {
      threshold_percent = threshold_rules.value
      spend_basis       = "CURRENT_SPEND"
    }
  }

  all_updates_rule {
    monitoring_notification_channels = local.alert_channel_id != null ? [local.alert_channel_id] : []
    disable_default_iam_recipients   = false
  }

  lifecycle {
    precondition {
      condition     = local.resolved_billing_account_id != ""
      error_message = "billing_account_id could not be discovered from google_project; pass billing_account_id explicitly or set enable_monthly_budget = false."
    }
  }

  depends_on = [
    google_project_service.apis,
    google_monitoring_notification_channel.alert_email,
  ]
}

# ==============================================================================
# 7. Shared Layer 0 Nonprod Redis (Default: $0/mo Self-Hosted e2-micro + ACLs)
#    All nonprod/staging sites share one Private-IP Redis 7.2 instance with
#    per-site Redis 7.2 ACLs (`user default off`, prefix/channel isolation,
#    zero-downtime ACL LOAD hot-reload). Fail closed if >1 client requests
#    Memorystore Basic/Standard (single shared AUTH password, no per-app ACLs).
# ==============================================================================
resource "terraform_data" "nonprod_redis_acl_isolation_guard" {
  input = {
    mode         = var.nonprod_redis_mode
    client_count = length(var.nonprod_redis_clients)
  }

  lifecycle {
    precondition {
      condition     = !(local.enable_nonprod_redis && var.nonprod_redis_mode == "memorystore" && length(var.nonprod_redis_clients) > 1)
      error_message = "Shared Layer 0 nonprod_redis with >1 client cannot use nonprod_redis_mode = 'memorystore' because Cloud Memorystore Basic/Standard lacks per-client ACLs. Use nonprod_redis_mode = 'self_hosted' (Redis 7.2 ACLs) or provision per-app Memorystore instances."
    }
  }
}

module "nonprod_redis" {
  count  = local.enable_nonprod_redis ? 1 : 0
  source = "../saas_gcp_redis"

  project_id                    = var.project_id
  region                        = var.region
  zone                          = var.nonprod_redis_zone
  name_prefix                   = var.nonprod_redis_name_prefix
  redis_mode                    = var.nonprod_redis_mode
  vpc_id                        = google_compute_network.shared_vpc.id
  subnetwork_id                 = google_compute_subnetwork.cloud_run_direct_egress.id
  allowed_source_cidrs          = [var.direct_egress_cidr]
  high_availability_mode        = false
  machine_type                  = var.nonprod_redis_machine_type
  boot_disk_size_gb             = var.nonprod_redis_boot_disk_size_gb
  boot_disk_type                = var.nonprod_redis_boot_disk_type
  maxmemory                     = var.nonprod_redis_maxmemory
  acl_sync_interval             = var.nonprod_redis_acl_sync_interval
  docker_image                  = var.nonprod_redis_mode == "self_hosted" ? "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.dockerhub_remote[0].repository_id}/${var.nonprod_redis_docker_image_tag}" : ""
  docker_registry_repo_name     = var.nonprod_redis_mode == "self_hosted" ? google_artifact_registry_repository.dockerhub_remote[0].repository_id : ""
  docker_registry_repo_location = var.region
  acl_clients                   = var.nonprod_redis_clients

  labels = {
    managed_by  = "saas-gcp-foundation"
    environment = "nonprod"
  }

  depends_on = [
    terraform_data.nonprod_redis_acl_isolation_guard,
    google_project_service.apis,
    google_service_networking_connection.private_vpc_connection,
    google_artifact_registry_repository.dockerhub_remote,
  ]
}

# ==============================================================================
# 8. Optional Shared Layer 0 Production Redis (Default: prod_redis_mode = "none")
#    Completely separate instance from nonprod_redis. When enabled for multiple
#    production apps, fail closed unless prod_redis_mode = "self_hosted" (Redis
#    7.2 per-site ACLs + zero-downtime ACL LOAD), because Cloud Memorystore
#    Basic/Standard uses a single shared AUTH password with no per-app ACLs.
# ==============================================================================
resource "terraform_data" "prod_redis_acl_isolation_guard" {
  input = {
    mode         = var.prod_redis_mode
    client_count = length(var.prod_redis_clients)
  }

  lifecycle {
    precondition {
      condition     = !(local.enable_prod_redis && var.prod_redis_mode == "memorystore" && length(var.prod_redis_clients) > 1)
      error_message = "Shared Layer 0 prod_redis with >1 client cannot use prod_redis_mode = 'memorystore' because Cloud Memorystore Basic/Standard lacks per-client ACLs. Use prod_redis_mode = 'self_hosted' (Redis 7.2 ACLs) or provision per-app Memorystore instances."
    }
    precondition {
      condition     = !(local.enable_prod_redis && var.prod_redis_name_prefix == var.nonprod_redis_name_prefix)
      error_message = "prod_redis_name_prefix must be distinct from nonprod_redis_name_prefix to keep production and staging Redis strictly isolated."
    }
  }
}

module "prod_redis" {
  count  = local.enable_prod_redis ? 1 : 0
  source = "../saas_gcp_redis"

  project_id                    = var.project_id
  region                        = var.region
  zone                          = var.prod_redis_zone
  name_prefix                   = var.prod_redis_name_prefix
  redis_mode                    = var.prod_redis_mode
  vpc_id                        = google_compute_network.shared_vpc.id
  subnetwork_id                 = google_compute_subnetwork.cloud_run_direct_egress.id
  allowed_source_cidrs          = [var.direct_egress_cidr]
  high_availability_mode        = var.high_availability_mode
  machine_type                  = var.prod_redis_machine_type
  boot_disk_size_gb             = var.prod_redis_boot_disk_size_gb
  boot_disk_type                = var.prod_redis_boot_disk_type
  maxmemory                     = var.prod_redis_maxmemory
  container_memory_limit        = var.prod_redis_container_memory_limit
  acl_sync_interval             = var.prod_redis_acl_sync_interval
  docker_image                  = var.prod_redis_mode == "self_hosted" ? "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.dockerhub_remote[0].repository_id}/${var.prod_redis_docker_image_tag}" : ""
  docker_registry_repo_name     = var.prod_redis_mode == "self_hosted" ? google_artifact_registry_repository.dockerhub_remote[0].repository_id : ""
  docker_registry_repo_location = var.region
  acl_clients                   = var.prod_redis_clients

  labels = {
    managed_by  = "saas-gcp-foundation"
    environment = "production"
  }

  depends_on = [
    terraform_data.prod_redis_acl_isolation_guard,
    google_project_service.apis,
    google_service_networking_connection.private_vpc_connection,
    google_artifact_registry_repository.dockerhub_remote,
  ]
}
