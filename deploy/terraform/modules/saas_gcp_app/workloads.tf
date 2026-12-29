# ==============================================================================
# 1A. Internal Cloud Run v2 Services (provisioned first for sibling URI injection)
# ==============================================================================
module "internal_services" {
  source   = "./modules/cloud_run_service"
  for_each = local.env_internal_services

  project_id = local.project_id
  location   = local.region
  name       = each.value.name
  ingress    = each.value.cfg.ingress

  labels = merge(
    {
      app         = var.app_name
      environment = each.value.env_cfg.deployment_env
    },
    each.value.cfg.labels,
  )

  service_account_email = google_service_account.workload_sa[each.value.sa_matrix_key].email
  image                 = each.value.image
  command               = each.value.cfg.command
  args                  = each.value.args
  port                  = each.value.cfg.port
  cpu                   = each.value.cpu
  memory                = each.value.memory
  cpu_idle              = each.value.cpu_idle
  startup_cpu_boost     = each.value.cfg.startup_cpu_boost
  timeout               = each.value.timeout
  concurrency           = each.value.concurrency
  session_affinity      = each.value.cfg.session_affinity
  min_instance_count    = each.value.min_instances
  max_instance_count    = each.value.max_instances
  attach_vpc            = each.value.cfg.attach_vpc
  vpc_network           = var.foundation.vpc_id
  vpc_subnetwork        = var.foundation.direct_egress_subnet_id
  vpc_egress            = each.value.cfg.vpc_egress
  startup_probe_path    = each.value.cfg.startup_probe_path
  liveness_probe_path   = each.value.cfg.liveness_probe_path

  gcs_volumes = [
    for vol in each.value.cfg.gcs_volumes : {
      name       = vol.name
      bucket     = vol.use_env_bucket ? google_storage_bucket.env_bucket[each.value.env_key].name : trimspace(vol.bucket)
      mount_path = vol.mount_path
      read_only  = vol.read_only
    }
  ]

  env_vars = merge(
    each.value.saas_env_vars,
    each.value.env_cfg.extra_env,
    each.value.cfg.env_vars,
    lookup(each.value.cfg.env_vars_by_env, each.value.env_key, {}),
    each.value.shared_db_env_vars,
    each.value.cfg.db_pool_per_instance > 0 ? { DB_POOL_MAX_CONNECTIONS = tostring(each.value.cfg.db_pool_per_instance) } : {},
    (trimspace(each.value.cfg.inject_scheduler_sa_env_name) != "" && local.has_scheduler_workloads) ? {
      (trimspace(each.value.cfg.inject_scheduler_sa_env_name)) = google_service_account.scheduler_sa[each.value.env_key].email
    } : {},
    (trimspace(each.value.cfg.inject_scheduler_audience_env_name) != "" && local.has_scheduler_workloads) ? {
      (trimspace(each.value.cfg.inject_scheduler_audience_env_name)) = local.service_deterministic_urls[each.key]
    } : {},
  )

  secret_env_vars = each.value.effective_secret_env_vars

  depends_on = [
    terraform_data.db_connection_budget,
    terraform_data.external_secrets_ready,
    google_secret_manager_secret_version.app_db_url,
    google_secret_manager_secret_version.shared_writer_db_url,
    google_secret_manager_secret_version.shared_reader_db_url,
    google_secret_manager_secret_iam_member.workload_secret_access,
    google_storage_bucket_iam_member.workload_gcs_access,
    google_project_iam_member.workload_project_roles,
    google_kms_crypto_key_iam_member.workload_kms_access,
  ]
}

# ==============================================================================
# 1B. Cloud Run v2 Services (environments x services)
# ==============================================================================
module "services" {
  source   = "./modules/cloud_run_service"
  for_each = local.env_services

  project_id = local.project_id
  location   = local.region
  name       = each.value.name
  ingress    = each.value.cfg.ingress

  labels = merge(
    {
      app         = var.app_name
      environment = each.value.env_cfg.deployment_env
    },
    each.value.cfg.labels,
  )

  service_account_email = google_service_account.workload_sa[each.value.sa_matrix_key].email
  image                 = each.value.image
  command               = each.value.cfg.command
  args                  = each.value.args
  port                  = each.value.cfg.port
  cpu                   = each.value.cpu
  memory                = each.value.memory
  cpu_idle              = each.value.cpu_idle
  startup_cpu_boost     = each.value.cfg.startup_cpu_boost
  timeout               = each.value.timeout
  concurrency           = each.value.concurrency
  session_affinity      = each.value.cfg.session_affinity
  min_instance_count    = each.value.min_instances
  max_instance_count    = each.value.max_instances
  attach_vpc            = each.value.cfg.attach_vpc
  vpc_network           = var.foundation.vpc_id
  vpc_subnetwork        = var.foundation.direct_egress_subnet_id
  vpc_egress            = each.value.cfg.vpc_egress
  startup_probe_path    = each.value.cfg.startup_probe_path
  liveness_probe_path   = each.value.cfg.liveness_probe_path

  gcs_volumes = [
    for vol in each.value.cfg.gcs_volumes : {
      name       = vol.name
      bucket     = vol.use_env_bucket ? google_storage_bucket.env_bucket[each.value.env_key].name : trimspace(vol.bucket)
      mount_path = vol.mount_path
      read_only  = vol.read_only
    }
  ]

  env_vars = merge(
    each.value.saas_env_vars,
    each.value.env_cfg.extra_env,
    each.value.cfg.env_vars,
    lookup(each.value.cfg.env_vars_by_env, each.value.env_key, {}),
    each.value.shared_db_env_vars,
    {
      for env_name, target_internal_key in each.value.cfg.internal_service_url_env_vars :
      env_name => module.internal_services["${each.value.env_key}-${target_internal_key}"].uri
      if contains(keys(local.env_internal_services), "${each.value.env_key}-${target_internal_key}")
    },
    each.value.cfg.db_pool_per_instance > 0 ? { DB_POOL_MAX_CONNECTIONS = tostring(each.value.cfg.db_pool_per_instance) } : {},
    (trimspace(each.value.cfg.inject_scheduler_sa_env_name) != "" && local.has_scheduler_workloads) ? {
      (trimspace(each.value.cfg.inject_scheduler_sa_env_name)) = google_service_account.scheduler_sa[each.value.env_key].email
    } : {},
    (trimspace(each.value.cfg.inject_scheduler_audience_env_name) != "" && local.has_scheduler_workloads) ? {
      (trimspace(each.value.cfg.inject_scheduler_audience_env_name)) = local.service_deterministic_urls[each.key]
    } : {},
  )

  secret_env_vars = each.value.effective_secret_env_vars

  depends_on = [
    terraform_data.db_connection_budget,
    terraform_data.external_secrets_ready,
    google_secret_manager_secret_version.app_db_url,
    google_secret_manager_secret_version.shared_writer_db_url,
    google_secret_manager_secret_version.shared_reader_db_url,
    google_secret_manager_secret_iam_member.workload_secret_access,
    google_storage_bucket_iam_member.workload_gcs_access,
    google_project_iam_member.workload_project_roles,
    google_kms_crypto_key_iam_member.workload_kms_access,
  ]
}

locals {
  all_service_refs = merge(
    {
      for k, m in module.internal_services : k => {
        project  = m.project
        location = m.location
        name     = m.name
        uri      = m.uri
      }
    },
    {
      for k, m in module.services : k => {
        project  = m.project
        location = m.location
        name     = m.name
        uri      = m.uri
      }
    },
  )

  service_sa_invoker_bindings = {
    for pair in flatten([
      for svc_id, svc in local.all_service_configs : [
        for caller_sa_key in distinct(svc.cfg.invoker_sa_keys) : {
          id            = "${svc_id}-invoker-${caller_sa_key}"
          svc_id        = svc_id
          sa_matrix_key = "${svc.env_key}-${caller_sa_key}"
        }
        if contains(keys(local.env_service_accounts), "${svc.env_key}-${caller_sa_key}")
      ]
    ]) : pair.id => pair
  }

  job_sa_invoker_bindings = {
    for pair in flatten([
      for job_id, job in local.env_jobs : [
        for caller_sa_key in distinct(job.cfg.invoker_sa_keys) : {
          id            = "${job_id}-invoker-${caller_sa_key}"
          job_id        = job_id
          sa_matrix_key = "${job.env_key}-${caller_sa_key}"
        }
        if contains(keys(local.env_service_accounts), "${job.env_key}-${caller_sa_key}")
      ]
    ]) : pair.id => pair
  }
}

resource "google_cloud_run_v2_service_iam_member" "public_invoker" {
  for_each = {
    for id, item in local.all_service_configs : id => item
    if item.cfg.public_invoker
  }

  project  = local.all_service_refs[each.key].project
  location = local.all_service_refs[each.key].location
  name     = local.all_service_refs[each.key].name
  role     = "roles/run.invoker"
  member   = "allUsers"
}

resource "google_cloud_run_v2_service_iam_member" "sa_invoker" {
  for_each = local.service_sa_invoker_bindings
  project  = local.all_service_refs[each.value.svc_id].project
  location = local.all_service_refs[each.value.svc_id].location
  name     = local.all_service_refs[each.value.svc_id].name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.workload_sa[each.value.sa_matrix_key].email}"

  depends_on = [terraform_data.db_connection_budget]
}

# ==============================================================================
# 2. Cloud Run v2 Jobs (environments x jobs — migrate, backtest, benchmark)
#    Uses google-beta to support Gen2 GCS FUSE volume mounts on jobs.
# ==============================================================================
resource "google_cloud_run_v2_job" "jobs" {
  provider = google-beta
  for_each = local.env_jobs
  project  = local.project_id
  name     = each.value.name
  location = local.region

  labels = {
    app         = var.app_name
    environment = each.value.env_cfg.deployment_env
  }

  template {
    task_count  = each.value.cfg.task_count
    parallelism = each.value.cfg.parallelism

    template {
      service_account       = google_service_account.workload_sa[each.value.sa_matrix_key].email
      timeout               = each.value.cfg.timeout
      max_retries           = each.value.cfg.max_retries
      execution_environment = "EXECUTION_ENVIRONMENT_GEN2"

      dynamic "vpc_access" {
        for_each = each.value.cfg.attach_vpc ? [1] : []
        content {
          network_interfaces {
            network    = var.foundation.vpc_id
            subnetwork = var.foundation.direct_egress_subnet_id
          }
          egress = each.value.cfg.vpc_egress
        }
      }

      dynamic "volumes" {
        for_each = each.value.cfg.gcs_volumes
        content {
          name = volumes.value.name
          gcs {
            bucket    = volumes.value.use_env_bucket ? google_storage_bucket.env_bucket[each.value.env_key].name : trimspace(volumes.value.bucket)
            read_only = volumes.value.read_only
          }
        }
      }

      containers {
        image   = each.value.image
        command = length(each.value.cfg.command) > 0 ? each.value.cfg.command : null
        args    = length(each.value.args) > 0 ? each.value.args : null

        resources {
          limits = {
            cpu    = each.value.cfg.cpu
            memory = each.value.cfg.memory
          }
        }

        dynamic "volume_mounts" {
          for_each = each.value.cfg.gcs_volumes
          content {
            name       = volume_mounts.value.name
            mount_path = volume_mounts.value.mount_path
          }
        }

        dynamic "env" {
          for_each = merge(
            each.value.saas_env_vars,
            each.value.env_cfg.extra_env,
            each.value.cfg.env_vars,
            lookup(each.value.cfg.env_vars_by_env, each.value.env_key, {}),
            each.value.cfg.db_pool_per_task > 0 ? { DB_POOL_MAX_CONNECTIONS = tostring(each.value.cfg.db_pool_per_task) } : {},
          )
          content {
            name  = env.key
            value = env.value
          }
        }

        dynamic "env" {
          for_each = each.value.effective_secret_env_vars
          content {
            name = env.key
            value_source {
              secret_key_ref {
                secret  = env.value
                version = "latest"
              }
            }
          }
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [
      client,
      client_version,
      template[0].template[0].containers[0].image,
    ]

    precondition {
      condition     = can(regex("^[a-z]([-a-z0-9]{0,61}[a-z0-9])?$", each.value.name))
      error_message = "Cloud Run v2 job name '${each.value.name}' must be lowercase alphanumeric/hyphen (1-63 chars) starting with a letter and ending with a letter or digit."
    }
  }

  depends_on = [
    terraform_data.db_connection_budget,
    terraform_data.external_secrets_ready,
    google_secret_manager_secret_version.app_db_url,
    google_secret_manager_secret_version.migrator_db_url,
    google_secret_manager_secret_iam_member.workload_secret_access,
    google_storage_bucket_iam_member.workload_gcs_access,
    google_project_iam_member.workload_project_roles,
    google_kms_crypto_key_iam_member.workload_kms_access,
  ]
}

resource "google_cloud_run_v2_job_iam_member" "job_sa_invoker" {
  for_each = local.job_sa_invoker_bindings
  project  = google_cloud_run_v2_job.jobs[each.value.job_id].project
  location = google_cloud_run_v2_job.jobs[each.value.job_id].location
  name     = google_cloud_run_v2_job.jobs[each.value.job_id].name
  role     = "roles/run.developer"
  member   = "serviceAccount:${google_service_account.workload_sa[each.value.sa_matrix_key].email}"

  depends_on = [terraform_data.db_connection_budget]
}

# ==============================================================================
# 2B. Shared Cross-Environment Cloud Run v2 Jobs (e.g. migrate-market, snapshot)
# ==============================================================================
locals {
  shared_job_sa_invoker_bindings = {
    for pair in flatten([
      for job_key, job in local.normalized_shared_jobs : [
        for env_key in distinct([
          for e in job.cfg.invoker_envs : trimspace(e)
          if trimspace(e) != ""
          ]) : [
          for caller_sa_key in distinct(job.cfg.invoker_sa_keys) : {
            id            = "${job_key}-${env_key}-invoker-${caller_sa_key}"
            job_key       = job_key
            sa_matrix_key = "${env_key}-${caller_sa_key}"
          }
          if contains(keys(local.env_service_accounts), "${env_key}-${caller_sa_key}")
        ]
      ]
    ]) : pair.id => pair
  }
}

resource "google_cloud_run_v2_job" "shared_jobs" {
  provider = google-beta
  for_each = local.normalized_shared_jobs
  project  = local.project_id
  name     = each.value.name
  location = local.region

  labels = {
    app         = var.app_name
    environment = "shared"
  }

  template {
    task_count  = each.value.cfg.task_count
    parallelism = each.value.cfg.parallelism

    template {
      service_account       = google_service_account.shared_job_sa[each.key].email
      timeout               = each.value.cfg.timeout
      max_retries           = each.value.cfg.max_retries
      execution_environment = "EXECUTION_ENVIRONMENT_GEN2"

      dynamic "vpc_access" {
        for_each = each.value.cfg.attach_vpc ? [1] : []
        content {
          network_interfaces {
            network    = var.foundation.vpc_id
            subnetwork = var.foundation.direct_egress_subnet_id
          }
          egress = each.value.cfg.vpc_egress
        }
      }

      dynamic "volumes" {
        for_each = each.value.cfg.gcs_volumes
        content {
          name = volumes.value.name
          gcs {
            bucket    = trimspace(volumes.value.bucket)
            read_only = volumes.value.read_only
          }
        }
      }

      containers {
        image   = each.value.image
        command = length(each.value.cfg.command) > 0 ? each.value.cfg.command : null
        args    = length(each.value.cfg.args) > 0 ? each.value.cfg.args : null

        resources {
          limits = {
            cpu    = each.value.cfg.cpu
            memory = each.value.cfg.memory
          }
        }

        dynamic "volume_mounts" {
          for_each = each.value.cfg.gcs_volumes
          content {
            name       = volume_mounts.value.name
            mount_path = volume_mounts.value.mount_path
          }
        }

        dynamic "env" {
          for_each = merge(
            each.value.cfg.env_vars,
            each.value.cfg.db_pool_per_task > 0 && trimspace(each.value.cfg.pool_env_var_name) != "" ? {
              (trimspace(each.value.cfg.pool_env_var_name)) = tostring(each.value.cfg.db_pool_per_task)
            } : {},
          )
          content {
            name  = env.key
            value = env.value
          }
        }

        dynamic "env" {
          for_each = each.value.effective_secret_env_vars
          content {
            name = env.key
            value_source {
              secret_key_ref {
                secret  = env.value
                version = "latest"
              }
            }
          }
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [
      client,
      client_version,
      template[0].template[0].containers[0].image,
    ]

    precondition {
      condition     = can(regex("^[a-z]([-a-z0-9]{0,61}[a-z0-9])?$", each.value.name))
      error_message = "Shared Cloud Run v2 job name '${each.value.name}' must be lowercase alphanumeric/hyphen (1-63 chars)."
    }
  }

  depends_on = [
    terraform_data.db_connection_budget,
    terraform_data.external_secrets_ready,
    google_secret_manager_secret_version.shared_migrator_db_url,
    google_secret_manager_secret_version.shared_writer_db_url,
    google_secret_manager_secret_version.shared_reader_db_url,
    google_secret_manager_secret_iam_member.shared_job_secret_access,
    google_storage_bucket_iam_member.shared_job_gcs_access,
  ]
}

resource "google_cloud_run_v2_job_iam_member" "shared_job_sa_invoker" {
  for_each = local.shared_job_sa_invoker_bindings
  project  = google_cloud_run_v2_job.shared_jobs[each.value.job_key].project
  location = google_cloud_run_v2_job.shared_jobs[each.value.job_key].location
  name     = google_cloud_run_v2_job.shared_jobs[each.value.job_key].name
  role     = "roles/run.developer"
  member   = "serviceAccount:${google_service_account.workload_sa[each.value.sa_matrix_key].email}"

  depends_on = [terraform_data.db_connection_budget]
}

# ==============================================================================
# 3. Conditional $0/mo Cloud Run Custom Domain Mappings
# ==============================================================================
resource "google_cloud_run_domain_mapping" "domains" {
  for_each = {
    for id, item in local.all_service_configs : id => item
    if item.domain != ""
  }

  project  = local.project_id
  location = local.region
  name     = each.value.domain

  metadata {
    namespace = local.project_id
  }

  spec {
    route_name = local.all_service_refs[each.key].name
  }

  lifecycle {
    precondition {
      condition     = contains(local.domain_mapping_supported_regions, local.region)
      error_message = "Cloud Run Domain Mappings are only supported by GCP in ${join(", ", sort(tolist(local.domain_mapping_supported_regions)))} (got '${local.region}'). Use one of these regions or front Cloud Run with Cloud Load Balancing / Firebase Hosting."
    }
  }
}
