output "service_urls" {
  description = "Map of <env>-<service> -> Cloud Run v2 *.run.app URI (covers both internal_services and services)"
  value       = { for k, svc in local.all_service_refs : k => svc.uri }
}

output "service_names" {
  description = "Map of <env>-<service> -> Cloud Run v2 service name (covers both internal_services and services)"
  value       = { for k, svc in local.all_service_refs : k => svc.name }
}

output "job_names" {
  description = "Map of <env>-<job> -> Cloud Run v2 job name"
  value       = { for k, job in google_cloud_run_v2_job.jobs : k => job.name }
}

output "cron_job_names" {
  description = "Map of <env>-<cron> -> Cloud Scheduler job name"
  value       = { for k, job in google_cloud_scheduler_job.cron_jobs : k => job.name }
}

output "workload_service_account_emails" {
  description = "Map of <env>-<sa_key> -> workload service account email"
  value       = { for k, sa in google_service_account.workload_sa : k => sa.email }
}

output "scheduler_service_account_emails" {
  description = "Map of <env> -> Cloud Scheduler service account email"
  value       = { for k, sa in google_service_account.scheduler_sa : k => sa.email }
}

output "deployer_service_account_email" {
  description = "Repo-scoped GitHub Actions keyless WIF deployer service account email"
  value       = google_service_account.deployer_sa.email
}

output "ci_reader_service_account_email" {
  description = "Optional read-only PR CI SDK reader service account email (null when enable_pr_ci_sdk_reader = false)"
  value       = var.enable_pr_ci_sdk_reader ? google_service_account.ci_reader_sa[0].email : null
}

output "artifact_registry_repository_url" {
  description = "Docker Artifact Registry base URL for this application"
  value       = "${local.region}-docker.pkg.dev/${local.project_id}/${google_artifact_registry_repository.app_repo.repository_id}"
}

output "github_actions_wif_config" {
  description = "Ready-to-copy GitHub Actions repository variables for keyless Workload Identity Federation"
  value = merge(
    {
      GCP_PROJECT_ID                 = local.project_id
      GCP_REGION                     = local.region
      GCP_WORKLOAD_IDENTITY_PROVIDER = var.foundation.wif_provider_name
      GCP_DEPLOYER_SERVICE_ACCOUNT   = google_service_account.deployer_sa.email
      GAR_REPOSITORY                 = "${local.region}-docker.pkg.dev/${local.project_id}/${google_artifact_registry_repository.app_repo.repository_id}"
    },
    var.enable_pr_ci_sdk_reader ? {
      GCP_CI_READER_SERVICE_ACCOUNT = google_service_account.ci_reader_sa[0].email
    } : {},
    var.foundation.sdk_registry_refs != null ? {
      GAR_PYTHON_REPO = trimspace(var.foundation.sdk_registry_refs.python_repo_id) != "" ? trimspace(var.foundation.sdk_registry_refs.python_repo_id) : var.foundation.sdk_registry_refs.python_repo_name
      GAR_NPM_REPO    = trimspace(var.foundation.sdk_registry_refs.npm_repo_id) != "" ? trimspace(var.foundation.sdk_registry_refs.npm_repo_id) : var.foundation.sdk_registry_refs.npm_repo_name
      COMPOSER_BUCKET = var.foundation.sdk_registry_refs.composer_bucket_name
    } : {},
  )
}

output "app_db_url_secret_ids" {
  description = "Map of <env> -> Secret Manager secret_id for the runtime app DATABASE_URL"
  value       = { for k, s in google_secret_manager_secret.app_db_url : k => s.secret_id }
}

output "migrator_db_url_secret_ids" {
  description = "Map of <env> -> Secret Manager secret_id for the migrator DATABASE_URL"
  value       = { for k, s in google_secret_manager_secret.migrator_db_url : k => s.secret_id }
}

output "app_db_user_names" {
  description = "Map of <env> -> PostgreSQL runtime role name (for --lockdown-role)"
  value       = { for k, u in google_sql_user.app_db_user : k => u.name }
}

output "shared_db_user_names" {
  description = "Map of <shared_db_key> -> { migrator, writer, reader } PostgreSQL role names"
  value = {
    for k, _ in local.normalized_shared_dbs : k => {
      migrator = google_sql_user.shared_migrator_db_user[k].name
      writer   = google_sql_user.shared_writer_db_user[k].name
      reader   = google_sql_user.shared_reader_db_user[k].name
    }
  }
}

output "shared_db_secret_ids" {
  description = "Map of <shared_db_key> -> { migrator, writer, reader } Secret Manager secret_ids"
  value = {
    for k, _ in local.normalized_shared_dbs : k => {
      migrator = google_secret_manager_secret.shared_migrator_db_url[k].secret_id
      writer   = google_secret_manager_secret.shared_writer_db_url[k].secret_id
      reader   = google_secret_manager_secret.shared_reader_db_url[k].secret_id
    }
  }
}

output "shared_job_names" {
  description = "Map of <shared_job_key> -> Cloud Run v2 shared job name"
  value       = { for k, job in google_cloud_run_v2_job.shared_jobs : k => job.name }
}

output "env_bucket_names" {
  description = "Map of <env> -> optional per-env GCS bucket name"
  value       = { for k, b in google_storage_bucket.env_bucket : k => b.name }
}

output "dns_records" {
  description = "DNS records for mapped custom domains (uses live Cloud Run resource_records when populated, including A/AAAA for apex domains and CNAME for subdomains)"
  value = {
    for k, item in local.all_service_configs : k => {
      fqdn   = item.domain
      type   = try(google_cloud_run_domain_mapping.domains[k].status[0].resource_records[0].type, "CNAME")
      target = try(google_cloud_run_domain_mapping.domains[k].status[0].resource_records[0].rrdata, "ghs.googlehosted.com.")
      records = [
        for rec in try(google_cloud_run_domain_mapping.domains[k].status[0].resource_records, []) : {
          name   = rec.name
          type   = rec.type
          rrdata = rec.rrdata
        }
      ]
    }
    if item.domain != ""
  }
}

output "domain_mapping_records" {
  description = "Authoritative Cloud Run domain mapping DNS records (all A, AAAA, or CNAME records returned by Google Cloud Run per mapped domain)"
  value = {
    for k, mapping in google_cloud_run_domain_mapping.domains : k => {
      domain = mapping.name
      records = [
        for rec in try(mapping.status[0].resource_records, []) : {
          name   = rec.name
          type   = rec.type
          rrdata = rec.rrdata
        }
      ]
    }
  }
}

output "monitoring_targets" {
  description = "Pre-formatted targets for direct wiring into modules/saas_gcp_monitoring (skips 5m uptime probes on cpu_idle=false services that can scale to 0 unless explicitly enabled)"
  value = {
    uptime_checks = {
      for k, item in local.uptime_check_service_configs : k => {
        host         = item.domain != "" ? item.domain : replace(replace(local.all_service_refs[k].uri, "https://", ""), "/", "")
        path         = trimspace(item.cfg.startup_probe_path) != "" ? item.cfg.startup_probe_path : "/health"
        display_name = "${item.name} (${item.env_key})"
      }
    }
    cloud_run_services = {
      for k, item in local.all_service_configs : k => {
        service_name = local.all_service_refs[k].name
        display_name = "${item.name} (${item.env_key})"
      }
    }
    cloud_scheduler_jobs = {
      for k, job in google_cloud_scheduler_job.cron_jobs : k => {
        job_name     = job.name
        display_name = job.name
      }
    }
  }
}
