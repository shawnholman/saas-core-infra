output "service_urls" {
  description = "Cloud Run HTTPS *.run.app URLs for staging and production"
  value       = module.app.service_urls
}

output "github_actions_wif_config" {
  description = "Copy these outputs into your GitHub repository Actions variables for keyless CI/CD"
  value       = module.app.github_actions_wif_config
}

output "domain_mapping_records" {
  description = "Authoritative DNS records (A/AAAA for apex domains, CNAME for subdomains) to configure at your DNS provider"
  value       = module.app.domain_mapping_records
}

output "secret_ids" {
  description = "Secret Manager secret IDs to populate after initial terraform apply (e.g. INTERNAL_WORKER_SHARED_SECRET, optional EXTERNAL_DATABASE_URL mounted as DATABASE_URL)"
  value       = module.secrets.secret_env_vars_by_env
}
