output "foundation" {
  description = "Typed Layer 0 foundation descriptor consumed by modules/saas_gcp_app and modules/saas_gcp_monitoring"
  value = {
    project_id                         = var.project_id
    project_number                     = data.google_project.current.number
    region                             = var.region
    vpc_id                             = google_compute_network.shared_vpc.id
    vpc_name                           = google_compute_network.shared_vpc.name
    direct_egress_subnet_id            = google_compute_subnetwork.cloud_run_direct_egress.id
    direct_egress_subnet_name          = google_compute_subnetwork.cloud_run_direct_egress.name
    direct_egress_cidr                 = var.direct_egress_cidr
    cloud_sql_instance_name            = var.enable_cloud_sql ? google_sql_database_instance.shared_postgres[0].name : ""
    cloud_sql_connection_name          = var.enable_cloud_sql ? google_sql_database_instance.shared_postgres[0].connection_name : ""
    cloud_sql_private_ip               = var.enable_cloud_sql ? google_sql_database_instance.shared_postgres[0].private_ip_address : ""
    db_max_connections                 = local.db_max_connections
    preprovisioned_databases           = sort(keys(google_sql_database.preprovisioned_databases))
    wif_pool_name                      = google_iam_workload_identity_pool.github_pool.name
    wif_provider_name                  = google_iam_workload_identity_pool_provider.github_provider.name
    wif_lowercase_repo_attributes      = true
    cloudscheduler_service_agent_email = google_project_service_identity.cloudscheduler.email
    cloudrun_service_agent_email       = google_project_service_identity.cloudrun.email
    alert_notification_channel_id      = local.alert_channel_id
    dockerhub_remote_repo = local.enable_dockerhub_cache_repo ? {
      repository_id = google_artifact_registry_repository.dockerhub_remote[0].repository_id
      name          = google_artifact_registry_repository.dockerhub_remote[0].name
      location      = google_artifact_registry_repository.dockerhub_remote[0].location
      url           = "${google_artifact_registry_repository.dockerhub_remote[0].location}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.dockerhub_remote[0].repository_id}"
    } : null
    nonprod_redis = local.enable_nonprod_redis ? {
      mode                      = module.nonprod_redis[0].mode
      host                      = module.nonprod_redis[0].host
      port                      = module.nonprod_redis[0].port
      client_secret_ids         = module.nonprod_redis[0].client_secret_ids
      client_secret_version_ids = module.nonprod_redis[0].client_secret_version_ids
    } : null
    prod_redis = local.enable_prod_redis ? {
      mode                      = module.prod_redis[0].mode
      host                      = module.prod_redis[0].host
      port                      = module.prod_redis[0].port
      client_secret_ids         = module.prod_redis[0].client_secret_ids
      client_secret_version_ids = module.prod_redis[0].client_secret_version_ids
    } : null
    sdk_registry_refs = var.enable_sdk_registries ? {
      python_repo_id       = google_artifact_registry_repository.sdk_python[0].repository_id
      python_repo_name     = google_artifact_registry_repository.sdk_python[0].name
      python_repo_location = google_artifact_registry_repository.sdk_python[0].location
      python_repo_url      = "https://${google_artifact_registry_repository.sdk_python[0].location}-python.pkg.dev/${var.project_id}/${google_artifact_registry_repository.sdk_python[0].repository_id}/"
      npm_repo_id          = google_artifact_registry_repository.sdk_npm[0].repository_id
      npm_repo_name        = google_artifact_registry_repository.sdk_npm[0].name
      npm_repo_location    = google_artifact_registry_repository.sdk_npm[0].location
      npm_repo_url         = "https://${google_artifact_registry_repository.sdk_npm[0].location}-npm.pkg.dev/${var.project_id}/${google_artifact_registry_repository.sdk_npm[0].repository_id}/"
      composer_bucket_name = google_storage_bucket.composer_repo[0].name
      composer_repo_url    = "https://storage.googleapis.com/${google_storage_bucket.composer_repo[0].name}"
    } : null
  }
}

output "cloudscheduler_service_agent_email" {
  description = "GCP-managed Cloud Scheduler service agent email provisioned via google_project_service_identity"
  value       = google_project_service_identity.cloudscheduler.email
}

output "cloudrun_service_agent_email" {
  description = "GCP-managed Cloud Run service agent email provisioned via google_project_service_identity"
  value       = google_project_service_identity.cloudrun.email
}

output "apis_ready" {
  description = "Map of enabled GCP project API IDs for explicit downstream module dependencies"
  value       = { for k, v in google_project_service.apis : k => v.id }
}
