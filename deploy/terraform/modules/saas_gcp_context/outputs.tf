output "foundation" {
  description = "Layer 0 shared foundation descriptor (VPC, Cloud SQL, WIF, SDK registries, nonprod Redis, alert channel)"
  value       = local.foundation
  depends_on  = [terraform_data.context_guard]
}

output "site_id" {
  description = "Canonical site_id resolved by this context"
  value       = var.site_id
  depends_on  = [terraform_data.context_guard]
}

output "jwt_secret_ids_by_tier" {
  description = "Per-tier isolated Secret Manager secret IDs for this site's HS256 session JWT signing key"
  value       = local.site_jwt_secrets
  depends_on  = [terraform_data.context_guard]
}

output "worker_secret_ids_by_tier" {
  description = "Per-tier isolated Secret Manager secret IDs for this site's internal worker HMAC secret"
  value       = local.site_worker_secrets
  depends_on  = [terraform_data.context_guard]
}

output "control_plane_secrets" {
  description = "Formatted control_plane_secrets object compatible with modules/saas_gcp_app"
  value = {
    jwt_secret_ids_by_tier    = local.site_jwt_secrets
    worker_secret_ids_by_tier = local.site_worker_secrets
  }
  depends_on = [terraform_data.context_guard]
}

output "saas_core_urls_by_env" {
  description = "Resolved SaaS Core Control Plane base URL per active environment"
  value       = local.saas_core_urls_by_env
  depends_on  = [terraform_data.context_guard]
}

output "saas_ai_urls_by_env" {
  description = "Resolved SaaS Core AI Gateway base URL per active environment"
  value       = local.saas_ai_urls_by_env
  depends_on  = [terraform_data.context_guard]
}

output "jwks_urls" {
  description = "Resolved RFC 7517 JWKS endpoint URL per active environment for ES256 JWT verification"
  value       = local.jwks_urls_by_env
  depends_on  = [terraform_data.context_guard]
}

output "identity_tenant_ids_by_env" {
  description = "Resolved Firebase Identity Platform tenant ID per active environment"
  value       = local.identity_tenant_ids_by_env
  depends_on  = [terraform_data.context_guard]
}

output "nonprod_redis" {
  description = "Optional Layer 0 shared nonprod Redis descriptor (host, mode, client_secret_ids)"
  value       = try(local.foundation.nonprod_redis, null)
  depends_on  = [terraform_data.context_guard]
}

output "prod_redis" {
  description = "Optional Layer 0 shared production Redis descriptor (host, mode, client_secret_ids; null when prod_redis_mode = 'none')"
  value       = try(local.foundation.prod_redis, null)
  depends_on  = [terraform_data.context_guard]
}

output "notification_channel_ids" {
  description = "Formatted list of Cloud Monitoring notification channel IDs ready for modules/saas_gcp_monitoring"
  value       = local.notification_channel_ids
  depends_on  = [terraform_data.context_guard]
}

output "context" {
  description = "Typed SaaS platform context bundle ready to pass directly into modules/saas_gcp_app.saas_context"
  value = {
    site_id                    = var.site_id
    jwt_secret_ids_by_tier     = local.site_jwt_secrets
    worker_secret_ids_by_tier  = local.site_worker_secrets
    saas_core_urls_by_env      = local.saas_core_urls_by_env
    saas_ai_urls_by_env        = local.saas_ai_urls_by_env
    jwks_urls                  = local.jwks_urls_by_env
    identity_tenant_ids_by_env = local.identity_tenant_ids_by_env
    firebase_project_id        = local.resolved_firebase_project_id
  }
  depends_on = [terraform_data.context_guard]
}
