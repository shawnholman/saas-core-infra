# ==============================================================================
# 1. Per-Environment Least-Privilege Workload Service Accounts
# ==============================================================================
resource "google_service_account" "workload_sa" {
  for_each     = local.env_service_accounts
  project      = local.project_id
  account_id   = each.value.account_id
  display_name = "${each.value.cfg.display_name} (${upper(each.value.env_key)})"

  lifecycle {
    precondition {
      condition     = can(regex("^[a-z][-a-z0-9]{4,28}[a-z0-9]$", each.value.account_id))
      error_message = "Workload service account account_id '${each.value.account_id}' must be 6-30 chars matching ^[a-z][-a-z0-9]{4,28}[a-z0-9]$."
    }
  }
}

locals {
  workload_project_role_bindings = {
    for pair in flatten([
      for sa_id, sa in local.env_service_accounts : [
        for role in sa.cfg.project_roles : {
          id    = "${sa_id}-${role}"
          sa_id = sa_id
          role  = role
        }
      ]
    ]) : pair.id => pair
  }

  # Auto-derived 1:1 Secret Manager allowlist strictly from each workload's post-merge mounted secrets
  # (shadowed base secrets overridden by secret_env_vars_by_env are never granted IAM).
  mounted_secret_ids_by_sa_matrix_key = {
    for sa_id, _ in local.env_service_accounts : sa_id => distinct([
      for secret_id in concat(
        flatten([
          for svc in values(local.all_service_configs) : values(svc.effective_secret_env_vars)
          if svc.sa_matrix_key == sa_id
        ]),
        flatten([
          for job in values(local.env_jobs) : values(job.effective_secret_env_vars)
          if job.sa_matrix_key == sa_id
        ]),
      ) : trimspace(secret_id)
      if trimspace(secret_id) != ""
    ])
  }

  # Explicit per-env/per-tier plus auto-derived mounted Secret Manager read bindings
  workload_secret_bindings = {
    for pair in flatten([
      for sa_id, sa in local.env_service_accounts : [
        for secret_id in distinct(concat(
          var.auto_grant_mounted_secrets ? lookup(local.mounted_secret_ids_by_sa_matrix_key, sa_id, []) : [],
          lookup(sa.cfg.secret_ids_by_env, sa.env_key, []),
          lookup(sa.cfg.secret_ids_by_tier, sa.tier, []),
          sa.cfg.grant_app_db_secret ? [local.normalized_envs[sa.env_key].app_db_url_secret_id] : [],
          sa.cfg.grant_migrator_db_secret ? [local.normalized_envs[sa.env_key].migrator_db_url_secret_id] : [],
          sa.cfg.grant_control_plane_jwt_secret && local.saas_auth_secrets_by_env[sa.env_key].jwt_secret_id != "" ? [local.saas_auth_secrets_by_env[sa.env_key].jwt_secret_id] : [],
          sa.cfg.grant_control_plane_worker_secret && local.saas_auth_secrets_by_env[sa.env_key].worker_secret_id != "" ? [local.saas_auth_secrets_by_env[sa.env_key].worker_secret_id] : [],
          )) : {
          id        = "${sa_id}-${secret_id}"
          sa_id     = sa_id
          secret_id = secret_id
        }
      ]
    ]) : pair.id => pair
  }

  # Static map keys prevent `Invalid for_each argument` when callers pass computed bucket names
  workload_gcs_bindings = {
    for pair in flatten([
      for sa_id, sa in local.env_service_accounts : concat(
        [
          for bind_key, b in sa.cfg.gcs_bucket_roles : {
            id     = "${sa_id}-${bind_key}"
            sa_id  = sa_id
            bucket = b.bucket
            role   = b.role
          }
        ],
        (trimspace(sa.cfg.grant_env_gcs_bucket_role) != "" && local.normalized_envs[sa.env_key].create_gcs_bucket) ? [
          {
            id     = "${sa_id}-env-bucket-${trimspace(sa.cfg.grant_env_gcs_bucket_role)}"
            sa_id  = sa_id
            bucket = google_storage_bucket.env_bucket[sa.env_key].name
            role   = trimspace(sa.cfg.grant_env_gcs_bucket_role)
          }
        ] : []
      )
    ]) : pair.id => pair
  }

  # Static map keys prevent `Invalid for_each argument` when callers pass computed KMS crypto_key_ids
  workload_kms_bindings = {
    for pair in flatten([
      for sa_id, sa in local.env_service_accounts : [
        for bind_key, k in sa.cfg.kms_crypto_key_roles : {
          id            = "${sa_id}-${bind_key}"
          sa_id         = sa_id
          crypto_key_id = k.crypto_key_id
          role          = k.role
        }
      ]
    ]) : pair.id => pair
  }
}

resource "google_project_iam_member" "workload_project_roles" {
  for_each = local.workload_project_role_bindings
  project  = local.project_id
  role     = each.value.role
  member   = "serviceAccount:${google_service_account.workload_sa[each.value.sa_id].email}"
}

resource "google_secret_manager_secret_iam_member" "workload_secret_access" {
  for_each  = local.workload_secret_bindings
  project   = local.project_id
  secret_id = each.value.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.workload_sa[each.value.sa_id].email}"

  depends_on = [
    terraform_data.db_connection_budget,
    google_secret_manager_secret.app_db_url,
    google_secret_manager_secret.migrator_db_url,
    google_secret_manager_secret.shared_migrator_db_url,
    google_secret_manager_secret.shared_writer_db_url,
    google_secret_manager_secret.shared_reader_db_url,
    terraform_data.external_secrets_ready,
  ]
}

resource "google_storage_bucket_iam_member" "workload_gcs_access" {
  for_each = local.workload_gcs_bindings
  bucket   = each.value.bucket
  role     = each.value.role
  member   = "serviceAccount:${google_service_account.workload_sa[each.value.sa_id].email}"

  depends_on = [google_storage_bucket.env_bucket]
}

resource "google_kms_crypto_key_iam_member" "workload_kms_access" {
  for_each      = local.workload_kms_bindings
  crypto_key_id = each.value.crypto_key_id
  role          = each.value.role
  member        = "serviceAccount:${google_service_account.workload_sa[each.value.sa_id].email}"
}

# ==============================================================================
# 2. Repo-Scoped Keyless WIF Deployer Service Account & Least-Privilege Grants
# ==============================================================================
resource "google_service_account" "deployer_sa" {
  project      = local.project_id
  account_id   = local.deployer_sa_account_id
  display_name = "${upper(var.app_name)} GitHub Actions CI/CD Deployer"

  lifecycle {
    precondition {
      condition     = can(regex("^[a-z][-a-z0-9]{4,28}[a-z0-9]$", local.deployer_sa_account_id))
      error_message = "Deployer service account account_id '${local.deployer_sa_account_id}' must be 6-30 chars matching ^[a-z][-a-z0-9]{4,28}[a-z0-9]$."
    }
  }
}

resource "google_service_account_iam_member" "deployer_wif_binding" {
  service_account_id = google_service_account.deployer_sa.name
  role               = "roles/iam.workloadIdentityUser"
  member = (
    try(var.foundation.wif_lowercase_repo_attributes, false)
    ? "principalSet://iam.googleapis.com/${var.foundation.wif_pool_name}/attribute.repository_ref_lower/${lower(var.github_repository)}:refs/heads/${var.deploy_branch}"
    : "principalSet://iam.googleapis.com/${var.foundation.wif_pool_name}/attribute.repository_ref/${var.github_repository}:refs/heads/${var.deploy_branch}"
  )

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_service_account_iam_member" "deployer_wif_release_tag_binding" {
  count              = var.allow_release_tag_wif ? 1 : 0
  service_account_id = google_service_account.deployer_sa.name
  role               = "roles/iam.workloadIdentityUser"
  member = (
    try(var.foundation.wif_lowercase_repo_attributes, false)
    ? "principalSet://iam.googleapis.com/${var.foundation.wif_pool_name}/attribute.release_tag_repo_lower/${lower(var.github_repository)}"
    : "principalSet://iam.googleapis.com/${var.foundation.wif_pool_name}/attribute.release_tag_repo/${var.github_repository}"
  )

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_artifact_registry_repository_iam_member" "deployer_gar_writer" {
  project    = local.project_id
  location   = google_artifact_registry_repository.app_repo.location
  repository = google_artifact_registry_repository.app_repo.name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.deployer_sa.email}"
}

resource "google_artifact_registry_repository_iam_member" "deployer_sdk_python_reader" {
  count      = var.grant_sdk_registry_reader && !var.grant_sdk_registry_writer && var.foundation.sdk_registry_refs != null ? 1 : 0
  project    = local.project_id
  location   = var.foundation.sdk_registry_refs.python_repo_location
  repository = var.foundation.sdk_registry_refs.python_repo_name
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${google_service_account.deployer_sa.email}"
}

resource "google_artifact_registry_repository_iam_member" "deployer_sdk_npm_reader" {
  count      = var.grant_sdk_registry_reader && !var.grant_sdk_registry_writer && var.foundation.sdk_registry_refs != null ? 1 : 0
  project    = local.project_id
  location   = var.foundation.sdk_registry_refs.npm_repo_location
  repository = var.foundation.sdk_registry_refs.npm_repo_name
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${google_service_account.deployer_sa.email}"
}

resource "google_storage_bucket_iam_member" "deployer_composer_reader" {
  count  = var.grant_sdk_registry_reader && !var.grant_sdk_registry_writer && var.foundation.sdk_registry_refs != null ? 1 : 0
  bucket = var.foundation.sdk_registry_refs.composer_bucket_name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.deployer_sa.email}"
}

resource "google_artifact_registry_repository_iam_member" "deployer_sdk_python_writer" {
  count      = var.grant_sdk_registry_writer && var.foundation.sdk_registry_refs != null ? 1 : 0
  project    = local.project_id
  location   = var.foundation.sdk_registry_refs.python_repo_location
  repository = var.foundation.sdk_registry_refs.python_repo_name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.deployer_sa.email}"
}

resource "google_artifact_registry_repository_iam_member" "deployer_sdk_npm_writer" {
  count      = var.grant_sdk_registry_writer && var.foundation.sdk_registry_refs != null ? 1 : 0
  project    = local.project_id
  location   = var.foundation.sdk_registry_refs.npm_repo_location
  repository = var.foundation.sdk_registry_refs.npm_repo_name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.deployer_sa.email}"
}

resource "google_storage_bucket_iam_member" "deployer_composer_writer" {
  count  = var.grant_sdk_registry_writer && var.foundation.sdk_registry_refs != null ? 1 : 0
  bucket = var.foundation.sdk_registry_refs.composer_bucket_name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.deployer_sa.email}"
}

resource "google_cloud_run_v2_service_iam_member" "deployer_run_developer" {
  for_each = local.all_service_configs
  project  = local.all_service_refs[each.key].project
  location = local.all_service_refs[each.key].location
  name     = local.all_service_refs[each.key].name
  role     = "roles/run.developer"
  member   = "serviceAccount:${google_service_account.deployer_sa.email}"
}

resource "google_cloud_run_v2_job_iam_member" "deployer_job_developer" {
  for_each = local.env_jobs
  project  = google_cloud_run_v2_job.jobs[each.key].project
  location = google_cloud_run_v2_job.jobs[each.key].location
  name     = google_cloud_run_v2_job.jobs[each.key].name
  role     = "roles/run.developer"
  member   = "serviceAccount:${google_service_account.deployer_sa.email}"
}

resource "google_service_account_iam_member" "deployer_act_as_workload" {
  for_each           = local.env_service_accounts
  service_account_id = google_service_account.workload_sa[each.key].name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.deployer_sa.email}"
}

# ==============================================================================
# 2B. Shared Cross-Environment Job Service Accounts & Least-Privilege Grants
# ==============================================================================
resource "google_service_account" "shared_job_sa" {
  for_each     = local.normalized_shared_jobs
  project      = local.project_id
  account_id   = each.value.service_account_id
  display_name = each.value.cfg.display_name

  lifecycle {
    precondition {
      condition     = can(regex("^[a-z][-a-z0-9]{4,28}[a-z0-9]$", each.value.service_account_id))
      error_message = "Shared job service account account_id '${each.value.service_account_id}' must be 6-30 chars matching ^[a-z][-a-z0-9]{4,28}[a-z0-9]$."
    }
  }
}

locals {
  shared_job_secret_bindings = {
    for pair in flatten([
      for job_key, job in local.normalized_shared_jobs : [
        for secret_id in distinct([
          for raw_secret_id in values(job.effective_secret_env_vars) : trimspace(raw_secret_id)
          if trimspace(raw_secret_id) != ""
          ]) : {
          id        = "${job_key}-${secret_id}"
          job_key   = job_key
          secret_id = secret_id
        }
      ]
    ]) : pair.id => pair
  }

  shared_job_gcs_bindings = {
    for pair in flatten([
      for job_key, job in local.normalized_shared_jobs : [
        for bind_key, b in job.cfg.gcs_bucket_roles : {
          id      = "${job_key}-${bind_key}"
          job_key = job_key
          bucket  = b.bucket
          role    = b.role
        }
      ]
    ]) : pair.id => pair
  }
}

resource "google_secret_manager_secret_iam_member" "shared_job_secret_access" {
  for_each  = local.shared_job_secret_bindings
  project   = local.project_id
  secret_id = each.value.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.shared_job_sa[each.value.job_key].email}"

  depends_on = [
    terraform_data.db_connection_budget,
    google_secret_manager_secret.shared_migrator_db_url,
    google_secret_manager_secret.shared_writer_db_url,
    google_secret_manager_secret.shared_reader_db_url,
    terraform_data.external_secrets_ready,
  ]
}

resource "google_storage_bucket_iam_member" "shared_job_gcs_access" {
  for_each = local.shared_job_gcs_bindings
  bucket   = each.value.bucket
  role     = each.value.role
  member   = "serviceAccount:${google_service_account.shared_job_sa[each.value.job_key].email}"
}

resource "google_cloud_run_v2_job_iam_member" "deployer_shared_job_developer" {
  for_each = local.normalized_shared_jobs
  project  = google_cloud_run_v2_job.shared_jobs[each.key].project
  location = google_cloud_run_v2_job.shared_jobs[each.key].location
  name     = google_cloud_run_v2_job.shared_jobs[each.key].name
  role     = "roles/run.developer"
  member   = "serviceAccount:${google_service_account.deployer_sa.email}"
}

resource "google_service_account_iam_member" "deployer_act_as_shared_job" {
  for_each           = local.normalized_shared_jobs
  service_account_id = google_service_account.shared_job_sa[each.key].name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.deployer_sa.email}"
}

# ==============================================================================
# 3. Optional Read-Only PR CI SDK Registry Reader SA (Keyless WIF for PRs)
#    deployer_sa is locked strictly to refs/heads/${var.deploy_branch}; this SA grants PR checks
#    read-only SDK pulls with zero Cloud Run, Secret Manager, or write access.
# ==============================================================================
resource "google_service_account" "ci_reader_sa" {
  count        = var.enable_pr_ci_sdk_reader ? 1 : 0
  project      = local.project_id
  account_id   = local.ci_reader_sa_account_id
  display_name = "${upper(var.app_name)} PR CI Read-Only SDK Registry Reader"

  lifecycle {
    precondition {
      condition     = can(regex("^[a-z][-a-z0-9]{4,28}[a-z0-9]$", local.ci_reader_sa_account_id))
      error_message = "PR CI reader service account account_id '${local.ci_reader_sa_account_id}' must be 6-30 chars matching ^[a-z][-a-z0-9]{4,28}[a-z0-9]$."
    }
  }
}

resource "google_service_account_iam_member" "ci_reader_wif_binding" {
  count              = var.enable_pr_ci_sdk_reader ? 1 : 0
  service_account_id = google_service_account.ci_reader_sa[0].name
  role               = "roles/iam.workloadIdentityUser"
  member = (
    try(var.foundation.wif_lowercase_repo_attributes, false)
    ? "principalSet://iam.googleapis.com/${var.foundation.wif_pool_name}/attribute.repository_lower/${lower(var.github_repository)}"
    : "principalSet://iam.googleapis.com/${var.foundation.wif_pool_name}/attribute.repository/${var.github_repository}"
  )

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_artifact_registry_repository_iam_member" "ci_reader_sdk_python" {
  count      = var.enable_pr_ci_sdk_reader && var.foundation.sdk_registry_refs != null ? 1 : 0
  project    = local.project_id
  location   = var.foundation.sdk_registry_refs.python_repo_location
  repository = var.foundation.sdk_registry_refs.python_repo_name
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${google_service_account.ci_reader_sa[0].email}"
}

resource "google_artifact_registry_repository_iam_member" "ci_reader_sdk_npm" {
  count      = var.enable_pr_ci_sdk_reader && var.foundation.sdk_registry_refs != null ? 1 : 0
  project    = local.project_id
  location   = var.foundation.sdk_registry_refs.npm_repo_location
  repository = var.foundation.sdk_registry_refs.npm_repo_name
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${google_service_account.ci_reader_sa[0].email}"
}

resource "google_storage_bucket_iam_member" "ci_reader_composer" {
  count  = var.enable_pr_ci_sdk_reader && var.foundation.sdk_registry_refs != null ? 1 : 0
  bucket = var.foundation.sdk_registry_refs.composer_bucket_name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.ci_reader_sa[0].email}"
}
