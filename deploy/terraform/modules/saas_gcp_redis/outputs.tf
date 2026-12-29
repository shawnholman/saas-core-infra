output "mode" {
  description = "Active Redis deployment mode ('memorystore' or 'self_hosted')"
  value       = var.redis_mode
}

output "host" {
  description = "Private IP address of the Redis instance (static internal IP in self_hosted mode)"
  value       = local.effective_host
}

output "port" {
  description = "Redis TCP port (6379)"
  value       = local.effective_port
}

output "client_secret_ids" {
  description = "Map of acl_clients key -> Secret Manager secret_id holding that client's authenticated REDIS_URL (known at plan time for for_each IAM wiring)"
  value       = { for k, c in local.normalized_clients : k => c.secret_id }
}

output "client_secret_version_ids" {
  description = "List of Secret Manager secret version IDs for wiring into external_secret_dependencies"
  value       = [for v in values(google_secret_manager_secret_version.client_redis_url) : v.id]
}

output "vm_service_account_email" {
  description = "Least-privilege service account email of the self_hosted Redis VM (null in memorystore mode)"
  value       = local.is_self_hosted ? google_service_account.redis_vm[0].email : null
}
