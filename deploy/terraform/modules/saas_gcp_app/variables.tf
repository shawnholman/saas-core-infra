variable "app_name" {
  description = "Short DNS/IAM-safe application prefix (e.g. saascore, acme-app, app-web)"
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,24}$", var.app_name))
    error_message = "app_name must be lowercase alphanumeric/hyphen, 2-25 chars, starting with a letter."
  }
}

variable "site_id" {
  description = "Canonical site_id in sites.yaml (or control-plane identifier)"
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9_]{1,63}$", var.site_id))
    error_message = "site_id must be lowercase alphanumeric/underscore matching ^[a-z][a-z0-9_]{1,63}$ (2-64 chars, starting with a letter, no hyphens)."
  }
}

variable "github_repository" {
  description = "GitHub repository in owner/repo format authorized to deploy this application via WIF"
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must match owner/repo format."
  }
}

variable "deploy_branch" {
  description = "Git branch authorized to authenticate as deployer_sa via GitHub Actions WIF (defaults to 'main')"
  type        = string
  default     = "main"

  validation {
    condition     = can(regex("^[A-Za-z0-9._/-]{1,128}$", var.deploy_branch)) && !startswith(var.deploy_branch, "/") && !endswith(var.deploy_branch, "/") && !strcontains(var.deploy_branch, "..") && !strcontains(var.deploy_branch, "//")
    error_message = "deploy_branch must be a valid Git branch name without leading/trailing slashes, '//', or '..'."
  }
}

variable "deployer_sa_account_id" {
  description = "Optional override for the WIF deployer service account ID (defaults to <app_name>-deployer-sa)"
  type        = string
  default     = ""
}

variable "enable_pr_ci_sdk_reader" {
  description = "Provision a read-only PR CI service account authorized via WIF for pull_request branches on github_repository to pull private SDKs from Artifact Registry / GCS Composer with zero Cloud Run or Secret Manager privileges"
  type        = bool
  default     = false
}

variable "ci_reader_sa_account_id" {
  description = "Optional override for the read-only PR CI SDK reader service account ID (defaults to <app_name>-ci-reader-sa)"
  type        = string
  default     = ""
}

variable "auto_grant_mounted_secrets" {
  description = "Automatically grant roles/secretmanager.secretAccessor on each workload SA for every static Secret Manager secret mounted by services/jobs using that SA (unioned with explicit service_accounts.secret_ids_by_* grants)"
  type        = bool
  default     = true
}

variable "scheduler_sa_account_id_by_env" {
  description = "Optional per-environment overrides for the Cloud Scheduler service account ID (defaults to <app_name>-scheduler-<env>-sa, auto-truncated with hash if > 30 chars)"
  type        = map(string)
  default     = {}
}

variable "artifact_registry_repo_id" {
  description = "Optional override for the app Docker Artifact Registry repo ID (defaults to <app_name>-repo)"
  type        = string
  default     = ""
}

variable "artifact_registry_description" {
  description = "Description for the app Docker Artifact Registry repository"
  type        = string
  default     = "Immutable Docker images managed by modules/saas_gcp_app"
}

variable "allow_release_tag_wif" {
  description = "Allow refs/tags/v* GitHub Actions workflows on github_repository to authenticate as deployer_sa (used for SDK release publishing)"
  type        = bool
  default     = false
}

variable "grant_sdk_registry_reader" {
  description = "Grant deployer_sa read-only access to the foundation Python/npm Artifact Registry repos and GCS Composer bucket"
  type        = bool
  default     = true
}

variable "grant_sdk_registry_writer" {
  description = "Grant deployer_sa write access to the foundation Python/npm Artifact Registry repos and GCS Composer bucket (used by the SDK publisher app)"
  type        = bool
  default     = false
}

variable "foundation" {
  description = "Typed foundation descriptor exported by modules/saas_gcp_foundation"
  type = object({
    project_id                         = string
    project_number                     = string
    region                             = string
    vpc_id                             = string
    direct_egress_subnet_id            = string
    cloud_sql_instance_name            = optional(string, "")
    cloud_sql_private_ip               = optional(string, "")
    db_max_connections                 = optional(number, 0)
    wif_pool_name                      = string
    wif_provider_name                  = string
    wif_lowercase_repo_attributes      = optional(bool, false)
    cloudscheduler_service_agent_email = optional(string, "")
    cloudrun_service_agent_email       = optional(string, "")
    sdk_registry_refs = optional(object({
      python_repo_id       = optional(string, "")
      python_repo_name     = string
      python_repo_location = string
      npm_repo_id          = optional(string, "")
      npm_repo_name        = string
      npm_repo_location    = string
      composer_bucket_name = string
    }), null)
  })
}

variable "db_connection_limit" {
  description = "Maximum PostgreSQL connections allocated to this application across all (env, service/job) combinations (<= foundation.db_max_connections; set 0 when foundation has enable_cloud_sql = false)"
  type        = number
  default     = 0

  validation {
    condition     = var.db_connection_limit >= 0
    error_message = "db_connection_limit must be >= 0."
  }
}

variable "images" {
  description = "Map of image_key -> immutable Artifact Registry image URI (with @sha256 digest or bootstrap tag; missing/blank keys fall back to default_bootstrap_image)"
  type        = map(string)
  default     = {}
}

variable "default_bootstrap_image" {
  description = "Fallback container image URI used for initial one-shot Cloud Run bootstrap when an image_key is omitted or empty in var.images (subsequent rollouts managed by CI/CD)"
  type        = string
  default     = "us-docker.pkg.dev/cloudrun/container/hello"
}

variable "environments" {
  description = "Declarative environment definitions (arbitrary stages: staging/prod, staging1/staging2/prod, etc.)"
  type = map(object({
    tier                          = string
    deployment_env                = optional(string)
    site_env                      = optional(string)
    db_name                       = optional(string, "")
    create_database               = optional(bool, true)
    db_user_prefix                = optional(string)
    app_db_url_secret_id          = optional(string)
    migrator_db_url_secret_id     = optional(string)
    create_gcs_bucket             = optional(bool, false)
    gcs_bucket_name               = optional(string)
    gcs_noncurrent_retention_days = optional(number, 30)
    extra_env                     = optional(map(string), {})
  }))

  validation {
    condition = length(var.environments) > 0 && alltrue([
      for k, e in var.environments :
      contains(["nonprod", "prod"], e.tier)
      && can(regex("^[a-z0-9][a-z0-9_-]{0,31}$", k))
      && e.gcs_noncurrent_retention_days >= 0
      && floor(e.gcs_noncurrent_retention_days) == e.gcs_noncurrent_retention_days
    ])
    error_message = "Every environment key must match ^[a-z0-9][a-z0-9_-]{0,31}$, tier must be 'nonprod' or 'prod', and gcs_noncurrent_retention_days must be a non-negative integer."
  }
}

variable "control_plane_secrets" {
  description = "Optional tier-keyed Control Plane Secret Manager secret IDs for automatic least-privilege read grants to host apps"
  type = object({
    jwt_secret_ids_by_tier    = optional(map(string), {})
    worker_secret_ids_by_tier = optional(map(string), {})
  })
  default = null
}

variable "saas_context" {
  description = "Optional typed SaaS platform context exported by modules/saas_gcp_context.context (enables per-workload saas_auth and inject_saas_env)"
  type = object({
    site_id                    = string
    jwt_secret_ids_by_tier     = optional(map(string), {})
    worker_secret_ids_by_tier  = optional(map(string), {})
    saas_core_urls_by_env      = map(string)
    saas_ai_urls_by_env        = optional(map(string), {})
    jwks_urls                  = optional(map(string), {})
    identity_tenant_ids_by_env = optional(map(string), {})
    firebase_project_id        = optional(string, null)
  })
  default = null
}

variable "service_accounts" {
  description = "Least-privilege runtime/job service accounts instantiated per environment"
  type = map(object({
    account_id_by_env                 = optional(map(string), {})
    account_id_prefix                 = optional(string)
    display_name                      = string
    grant_app_db_secret               = optional(bool, false)
    grant_migrator_db_secret          = optional(bool, false)
    grant_control_plane_jwt_secret    = optional(bool, false)
    grant_control_plane_worker_secret = optional(bool, false)
    grant_env_gcs_bucket_role         = optional(string, "")
    secret_ids_by_env                 = optional(map(list(string)), {})
    secret_ids_by_tier                = optional(map(list(string)), {})
    project_roles                     = optional(list(string), [])
    gcs_bucket_roles = optional(map(object({
      bucket = string
      role   = string
    })), {})
    kms_crypto_key_roles = optional(map(object({
      crypto_key_id = string
      role          = string
    })), {})
  }))

  validation {
    condition = alltrue(flatten([
      for _, sa in var.service_accounts : concat(
        [
          for _, secret_ids in sa.secret_ids_by_env : [
            for sid in secret_ids : can(regex("^[A-Za-z0-9_-]{1,255}$", sid))
          ]
        ],
        [
          for _, secret_ids in sa.secret_ids_by_tier : [
            for sid in secret_ids : can(regex("^[A-Za-z0-9_-]{1,255}$", sid))
          ]
        ],
      )
    ]))
    error_message = "All secret_ids_by_env and secret_ids_by_tier entries must be short static Secret Manager secret IDs matching ^[A-Za-z0-9_-]{1,255}$."
  }
}

variable "internal_services" {
  description = "Internal Cloud Run v2 Services provisioned before var.services so sibling services can inject their URIs via internal_service_url_env_vars"
  type = map(object({
    name_by_env                        = optional(map(string), {})
    name_prefix                        = optional(string)
    service_account_key                = string
    image_key                          = string
    command                            = optional(list(string), [])
    args                               = optional(list(string), [])
    args_by_env                        = optional(map(list(string)), {})
    port                               = optional(number, 8080)
    cpu                                = optional(string, "1")
    cpu_by_env                         = optional(map(string), {})
    memory                             = optional(string, "512Mi")
    memory_by_env                      = optional(map(string), {})
    cpu_idle                           = optional(bool, true)
    cpu_idle_by_env                    = optional(map(bool), {})
    startup_cpu_boost                  = optional(bool, true)
    timeout                            = optional(string, "300s")
    timeout_by_env                     = optional(map(string), {})
    concurrency                        = optional(number, 80)
    concurrency_by_env                 = optional(map(number), {})
    session_affinity                   = optional(bool, false)
    ingress                            = optional(string, "INGRESS_TRAFFIC_INTERNAL_ONLY")
    public_invoker                     = optional(bool, false)
    invoker_sa_keys                    = optional(list(string), [])
    attach_vpc                         = optional(bool, true)
    vpc_egress                         = optional(string, "PRIVATE_RANGES_ONLY")
    db_pool_per_instance               = optional(number, 0)
    inject_app_db_url                  = optional(bool, false)
    app_db_url_env_name                = optional(string, "DATABASE_URL")
    inject_scheduler_sa_env_name       = optional(string, "")
    inject_scheduler_audience_env_name = optional(string, "")
    saas_auth                          = optional(string, "none")
    worker_secret_env_name             = optional(string, "INTERNAL_WORKER_SHARED_SECRET")
    inject_saas_env                    = optional(bool, false)
    min_instances_by_env               = optional(map(number), {})
    max_instances_by_env               = optional(map(number), {})
    labels                             = optional(map(string), {})
    env_vars                           = optional(map(string), {})
    env_vars_by_env                    = optional(map(map(string)), {})
    secret_env_vars                    = optional(map(string), {})
    secret_env_vars_by_env             = optional(map(map(string)), {})
    gcs_volumes = optional(list(object({
      name           = string
      bucket         = optional(string, "")
      use_env_bucket = optional(bool, false)
      mount_path     = string
      read_only      = optional(bool, false)
    })), [])
    shared_db_attachments = optional(map(object({
      env_var_name       = string
      read_only_env_name = optional(string, "")
      pool_env_var_name  = optional(string, "")
      pool_per_instance  = number
    })), {})
    startup_probe_path         = optional(string, "/health")
    liveness_probe_path        = optional(string, "/health")
    domain_by_env              = optional(map(string), {})
    enable_uptime_check        = optional(bool)
    enable_uptime_check_by_env = optional(map(bool), {})
  }))
  default = {}

  validation {
    condition = alltrue(flatten([
      for _, svc in var.internal_services : concat(
        [
          contains(["none", "jwt_only", "worker_only", "jwt_and_worker", "jwks_and_worker"], svc.saas_auth),
          trimspace(svc.worker_secret_env_name) != "",
        ],
        [for _, sid in svc.secret_env_vars : can(regex("^[A-Za-z0-9_-]{1,255}$", sid))],
        flatten([
          for _, env_map in svc.secret_env_vars_by_env : [
            for _, sid in env_map : can(regex("^[A-Za-z0-9_-]{1,255}$", sid))
          ]
        ]),
      )
    ]))
    error_message = "internal_services[*].saas_auth must be 'none', 'jwt_only', 'worker_only', 'jwt_and_worker', or 'jwks_and_worker', worker_secret_env_name must be non-empty, and all secret_env_vars* values must be valid Secret Manager secret IDs."
  }
}

variable "services" {
  description = "Cloud Run v2 Services instantiated across environments x services (default-deny public_invoker = false)"
  type = map(object({
    name_by_env                        = optional(map(string), {})
    name_prefix                        = optional(string)
    service_account_key                = string
    image_key                          = string
    command                            = optional(list(string), [])
    args                               = optional(list(string), [])
    args_by_env                        = optional(map(list(string)), {})
    port                               = optional(number, 8080)
    cpu                                = optional(string, "1")
    cpu_by_env                         = optional(map(string), {})
    memory                             = optional(string, "512Mi")
    memory_by_env                      = optional(map(string), {})
    cpu_idle                           = optional(bool, true)
    cpu_idle_by_env                    = optional(map(bool), {})
    startup_cpu_boost                  = optional(bool, true)
    timeout                            = optional(string, "300s")
    timeout_by_env                     = optional(map(string), {})
    concurrency                        = optional(number, 80)
    concurrency_by_env                 = optional(map(number), {})
    session_affinity                   = optional(bool, false)
    ingress                            = optional(string, "INGRESS_TRAFFIC_ALL")
    public_invoker                     = optional(bool, false)
    invoker_sa_keys                    = optional(list(string), [])
    attach_vpc                         = optional(bool, true)
    vpc_egress                         = optional(string, "PRIVATE_RANGES_ONLY")
    db_pool_per_instance               = optional(number, 0)
    inject_app_db_url                  = optional(bool, false)
    app_db_url_env_name                = optional(string, "DATABASE_URL")
    inject_scheduler_sa_env_name       = optional(string, "")
    inject_scheduler_audience_env_name = optional(string, "")
    saas_auth                          = optional(string, "none")
    worker_secret_env_name             = optional(string, "INTERNAL_WORKER_SHARED_SECRET")
    inject_saas_env                    = optional(bool, false)
    internal_service_url_env_vars      = optional(map(string), {})
    min_instances_by_env               = optional(map(number), {})
    max_instances_by_env               = optional(map(number), {})
    labels                             = optional(map(string), {})
    env_vars                           = optional(map(string), {})
    env_vars_by_env                    = optional(map(map(string)), {})
    secret_env_vars                    = optional(map(string), {})
    secret_env_vars_by_env             = optional(map(map(string)), {})
    gcs_volumes = optional(list(object({
      name           = string
      bucket         = optional(string, "")
      use_env_bucket = optional(bool, false)
      mount_path     = string
      read_only      = optional(bool, false)
    })), [])
    shared_db_attachments = optional(map(object({
      env_var_name       = string
      read_only_env_name = optional(string, "")
      pool_env_var_name  = optional(string, "")
      pool_per_instance  = number
    })), {})
    startup_probe_path         = optional(string, "/health")
    liveness_probe_path        = optional(string, "/health")
    domain_by_env              = optional(map(string), {})
    enable_uptime_check        = optional(bool)
    enable_uptime_check_by_env = optional(map(bool), {})
  }))
  default = {}

  validation {
    condition = alltrue(flatten([
      for _, svc in var.services : concat(
        [
          contains(["none", "jwt_only", "worker_only", "jwt_and_worker", "jwks_and_worker"], svc.saas_auth),
          trimspace(svc.worker_secret_env_name) != "",
        ],
        [for _, sid in svc.secret_env_vars : can(regex("^[A-Za-z0-9_-]{1,255}$", sid))],
        flatten([
          for _, env_map in svc.secret_env_vars_by_env : [
            for _, sid in env_map : can(regex("^[A-Za-z0-9_-]{1,255}$", sid))
          ]
        ]),
      )
    ]))
    error_message = "services[*].saas_auth must be 'none', 'jwt_only', 'worker_only', 'jwt_and_worker', or 'jwks_and_worker', worker_secret_env_name must be non-empty, and all secret_env_vars* values must be valid Secret Manager secret IDs."
  }
}

variable "jobs" {
  description = "Cloud Run v2 Jobs instantiated across environments x jobs (e.g. migrate, backtest, benchmark)"
  type = map(object({
    name_by_env              = optional(map(string), {})
    name_prefix              = optional(string)
    service_account_key      = string
    image_key                = string
    invoker_sa_keys          = optional(list(string), [])
    command                  = optional(list(string), [])
    args                     = optional(list(string), [])
    args_by_env              = optional(map(list(string)), {})
    inject_lockdown_role_arg = optional(bool, false)
    cpu                      = optional(string, "1")
    memory                   = optional(string, "512Mi")
    timeout                  = optional(string, "600s")
    max_retries              = optional(number, 0)
    task_count               = optional(number, 1)
    parallelism              = optional(number, 1)
    attach_vpc               = optional(bool, true)
    vpc_egress               = optional(string, "PRIVATE_RANGES_ONLY")
    db_pool_per_task         = optional(number, 0)
    inject_migrator_db_url   = optional(bool, false)
    migrator_db_url_env_name = optional(string, "DATABASE_URL")
    inject_app_db_url        = optional(bool, false)
    app_db_url_env_name      = optional(string, "DATABASE_URL")
    saas_auth                = optional(string, "none")
    worker_secret_env_name   = optional(string, "INTERNAL_WORKER_SHARED_SECRET")
    inject_saas_env          = optional(bool, false)
    env_vars                 = optional(map(string), {})
    env_vars_by_env          = optional(map(map(string)), {})
    secret_env_vars          = optional(map(string), {})
    secret_env_vars_by_env   = optional(map(map(string)), {})
    gcs_volumes = optional(list(object({
      name           = string
      bucket         = optional(string, "")
      use_env_bucket = optional(bool, false)
      mount_path     = string
      read_only      = optional(bool, false)
    })), [])
  }))
  default = {}

  validation {
    condition = alltrue(flatten([
      for _, job in var.jobs : concat(
        [
          contains(["none", "jwt_only", "worker_only", "jwt_and_worker", "jwks_and_worker"], job.saas_auth),
          trimspace(job.worker_secret_env_name) != "",
        ],
        [for _, sid in job.secret_env_vars : can(regex("^[A-Za-z0-9_-]{1,255}$", sid))],
        flatten([
          for _, env_map in job.secret_env_vars_by_env : [
            for _, sid in env_map : can(regex("^[A-Za-z0-9_-]{1,255}$", sid))
          ]
        ]),
      )
    ]))
    error_message = "jobs[*].saas_auth must be 'none', 'jwt_only', 'worker_only', 'jwt_and_worker', or 'jwks_and_worker', worker_secret_env_name must be non-empty, and all secret_env_vars* values must be valid Secret Manager secret IDs."
  }
}

variable "cron_jobs" {
  description = "OIDC-authenticated Cloud Scheduler HTTP cron jobs targeting managed Cloud Run services"
  type = map(object({
    service_key      = string
    name_by_env      = optional(map(string), {})
    suffix           = string
    description      = string
    schedule         = string
    time_zone        = optional(string, "Etc/UTC")
    uri_path         = string
    http_method      = optional(string, "POST")
    attempt_deadline = optional(string, "120s")
    retry_count      = optional(number, 2)
    headers          = optional(map(string), {})
    envs             = optional(list(string), [])
  }))
  default = {}
}

variable "scaling_schedules" {
  description = "Optional Cloud Scheduler jobs patching Cloud Run minInstanceCount/maxInstanceCount (e.g. market-hours schedules)"
  type = map(object({
    env_key       = string
    service_key   = string
    name          = string
    description   = string
    schedule      = string
    time_zone     = optional(string, "America/New_York")
    min_instances = number
    max_instances = number
  }))
  default = {}
}

variable "external_secret_dependencies" {
  description = "Optional list of external secret version IDs that must exist before Cloud Run services/jobs boot"
  type        = list(string)
  default     = []
}

variable "shared_databases" {
  description = "Optional cross-environment shared logical PostgreSQL databases on foundation Cloud SQL with migrator/writer/reader roles and per-env secret routing."
  type = map(object({
    db_name                   = string
    db_user_prefix            = optional(string)
    migrator_db_url_secret_id = optional(string)
    writer_db_url_secret_id   = optional(string)
    reader_db_url_secret_id   = optional(string)
    writer_env                = string
    deletion_policy           = optional(string, "ABANDON")
  }))
  default = {}

  validation {
    condition = alltrue([
      for db_key, sdb in var.shared_databases :
      can(regex("^[a-z][a-z0-9_]{0,31}$", db_key))
      && contains(["ABANDON", "DELETE"], sdb.deletion_policy)
      && can(regex("^[a-z][a-z0-9_]{1,62}$", sdb.db_name))
      && (sdb.db_user_prefix == null || sdb.db_user_prefix == "" || can(regex("^[a-z][a-z0-9_]{1,40}$", sdb.db_user_prefix)))
      && alltrue([
        for sid in [sdb.migrator_db_url_secret_id, sdb.writer_db_url_secret_id, sdb.reader_db_url_secret_id] :
        sid == null || sid == "" || can(regex("^[A-Za-z0-9_-]{1,255}$", sid))
      ])
      && trimspace(sdb.writer_env) != ""
    ])
    error_message = "shared_databases keys must match ^[a-z][a-z0-9_]{0,31}$, db_name must match ^[a-z][a-z0-9_]{1,62}$, optional db_user_prefix must match ^[a-z][a-z0-9_]{1,40}$, custom *_db_url_secret_id values must match ^[A-Za-z0-9_-]{1,255}$, writer_env must be non-empty, and deletion_policy must be 'ABANDON' or 'DELETE'."
  }
}

variable "shared_jobs" {
  description = "Environment-independent Cloud Run v2 Jobs (e.g. shared DB migrator, daily snapshot exporter/importer)."
  type = map(object({
    name                   = string
    service_account_id     = optional(string, "")
    display_name           = optional(string, "Shared Cloud Run Job Service Account")
    image_key              = string
    invoker_sa_keys        = optional(list(string), [])
    invoker_envs           = optional(list(string), [])
    command                = optional(list(string), [])
    args                   = optional(list(string), [])
    cpu                    = optional(string, "1")
    memory                 = optional(string, "512Mi")
    timeout                = optional(string, "600s")
    max_retries            = optional(number, 0)
    task_count             = optional(number, 1)
    parallelism            = optional(number, 1)
    attach_vpc             = optional(bool, true)
    vpc_egress             = optional(string, "PRIVATE_RANGES_ONLY")
    db_pool_per_task       = optional(number, 0)
    pool_env_var_name      = optional(string, "DB_POOL_MAX_CONNECTIONS")
    shared_db_key          = optional(string, "")
    shared_db_role         = optional(string, "reader")
    shared_db_env_var_name = optional(string, "DATABASE_URL")
    env_vars               = optional(map(string), {})
    secret_env_vars        = optional(map(string), {})
    gcs_volumes = optional(list(object({
      name       = string
      bucket     = string
      mount_path = string
      read_only  = optional(bool, false)
    })), [])
    gcs_bucket_roles = optional(map(object({
      bucket = string
      role   = string
    })), {})
  }))
  default = {}

  validation {
    condition = alltrue(flatten([
      for _, job in var.shared_jobs : concat(
        [contains(["migrator", "writer", "reader"], job.shared_db_role)],
        [for _, sid in job.secret_env_vars : can(regex("^[A-Za-z0-9_-]{1,255}$", sid))],
      )
    ]))
    error_message = "shared_jobs[*].shared_db_role must be 'migrator', 'writer', or 'reader', and secret_env_vars values must be valid Secret Manager secret IDs."
  }
}
