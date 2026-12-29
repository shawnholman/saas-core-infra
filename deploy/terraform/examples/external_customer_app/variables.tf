variable "project_id" {
  description = "Your Google Cloud Project ID"
  type        = string
}

variable "region" {
  description = "GCP region (use one of the 10 Cloud Run Domain Mapping regions such as us-east1, us-central1, europe-west1 if mapping custom domains)"
  type        = string
  default     = "us-east1"
}

variable "app_name" {
  description = "Short lowercase DNS/IAM-safe application prefix (2-25 chars, e.g. acme-chat)"
  type        = string
}

variable "site_id" {
  description = "Canonical site_id registered in your SaaS Core Control Plane"
  type        = string
}

variable "github_owner" {
  description = "GitHub username or organization owning your application repository"
  type        = string
}

variable "github_repository" {
  description = "GitHub repository slug in owner/repo format authorized via keyless WIF"
  type        = string
}

variable "deploy_branch" {
  description = "Git branch authorized to run production/staging deploys via WIF (default: main)"
  type        = string
  default     = "main"
}

variable "control_plane_url_by_env" {
  description = "Hosted SaaS Core Control Plane HTTPS base URLs by environment (staging and prod)"
  type        = map(string)
}

variable "ai_gateway_url_by_env" {
  description = "Optional SaaS Core AI Gateway HTTPS base URLs by environment (leave empty if AI Gateway is unused)"
  type        = map(string)
  default     = {}
}

variable "enable_cloud_sql" {
  description = "Set false for $0/mo Serverless mode using external Postgres (Neon/Supabase); set true to provision Cloud SQL PostgreSQL 16"
  type        = bool
  default     = false
}

variable "db_tier" {
  description = "Cloud SQL machine tier when enable_cloud_sql = true (e.g. 'db-f1-micro' ~$10/mo starter or 'db-custom-1-3840' ~$55/mo production)"
  type        = string
  default     = "db-f1-micro"
}

variable "db_max_connections" {
  description = "Cloud SQL max_connections flag when enable_cloud_sql = true (50 for db-f1-micro, 200 for db-custom-1-3840)"
  type        = number
  default     = 50
}

variable "app_db_connection_limit" {
  description = "Max PostgreSQL connections allocated to this app when enable_cloud_sql = true (<= db_max_connections)"
  type        = number
  default     = 20
}

variable "db_disk_size_gb" {
  description = "Cloud SQL initial disk size in GB when enable_cloud_sql = true"
  type        = number
  default     = 10
}

variable "db_disk_type" {
  description = "Cloud SQL disk type ('PD_SSD' or 'PD_HDD') when enable_cloud_sql = true"
  type        = string
  default     = "PD_SSD"
}

variable "enable_db_pitr" {
  description = "Enable 7-day point-in-time recovery on Cloud SQL (recommended true for production)"
  type        = bool
  default     = false
}

variable "enable_deletion_protection" {
  description = "Protect Cloud SQL from accidental terraform destroy (set true before launching production traffic)"
  type        = bool
  default     = false
}

variable "enable_monthly_budget" {
  description = "Create a GCP Billing Budget cap (requires Billing Account Admin permissions)"
  type        = bool
  default     = false
}

variable "monthly_budget_amount_usd" {
  description = "Monthly GCP billing budget cap in USD when enable_monthly_budget = true"
  type        = number
  default     = 50
}

variable "alert_notification_email" {
  description = "Optional email address for Cloud Monitoring uptime/error alerts"
  type        = string
  default     = ""
}

variable "domains_by_env" {
  description = "Optional verified custom domains by env (keep empty on first apply; populate in Phase 2 after `gcloud domains verify <root-domain>`)"
  type        = map(string)
  default     = {}
}

# Optional (Phase 2 — uncomment after running `terraform apply -target=module.app` if automating Cloud DNS in main.tf):
# variable "cloud_dns_managed_zone" {
#   description = "Cloud DNS managed zone name in var.project_id hosting your custom domain"
#   type        = string
# }
