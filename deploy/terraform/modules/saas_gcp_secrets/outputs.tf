output "secret_ids" {
  description = "Map of Secret Manager secret_id -> secret_id for all managed application secrets"
  value       = { for k, s in google_secret_manager_secret.managed : k => s.secret_id }
}

output "secret_version_ids" {
  description = "List of all managed Secret Manager version IDs (pass directly to modules/saas_gcp_app.external_secret_dependencies)"
  value = concat(
    [for v in values(google_secret_manager_secret_version.crypto_versions) : v.id],
    [for v in values(google_secret_manager_secret_version.placeholder_versions) : v.id],
  )
}

output "crypto_env_vars_by_env" {
  description = "Per-environment map of CONTAINER_ENV_NAME -> Secret Manager secret_id for auto-generated crypto_secrets"
  value       = local.crypto_env_vars_by_env
}

output "tier_env_vars_by_env" {
  description = "Per-environment map of CONTAINER_ENV_NAME -> Secret Manager secret_id for tier_secrets"
  value       = local.tier_env_vars_by_env
}

output "env_secret_vars_by_env" {
  description = "Per-environment map of CONTAINER_ENV_NAME -> Secret Manager secret_id for env_secrets"
  value       = local.env_secret_vars_by_env
}

output "shared_secret_env_vars" {
  description = "Flat map of CONTAINER_ENV_NAME -> Secret Manager secret_id for app-wide shared_secrets"
  value       = local.shared_secret_env_vars
}

output "secret_env_vars_by_env" {
  description = "Combined per-environment map of CONTAINER_ENV_NAME -> Secret Manager secret_id across all 4 secret scopes"
  value       = local.secret_env_vars_by_env
}
