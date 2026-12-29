variable "project_id" {
  description = "Google Cloud Project ID hosting the shared SaaS foundation"
  type        = string

  validation {
    condition     = length(trimspace(var.project_id)) > 0
    error_message = "project_id must be non-empty."
  }
}

variable "region" {
  description = "Primary GCP region for VPC egress subnet, Cloud SQL, Artifact Registry, and GCS"
  type        = string
  default     = "us-east1"
}

variable "vpc_name" {
  description = "Name of the shared custom-mode VPC network"
  type        = string
  default     = "saas-shared-vpc"
}

variable "private_ip_alloc_name" {
  description = "Name of the Private Service Access global IP range reservation"
  type        = string
  default     = "saas-private-ip-alloc"
}

variable "private_ip_address" {
  description = "Base private IP address for VPC peering range (must not overlap direct egress subnet)"
  type        = string
  default     = "10.64.0.0"
}

variable "private_ip_prefix_length" {
  description = "CIDR prefix length for VPC peering range"
  type        = number
  default     = 16
}

variable "direct_egress_subnet_name" {
  description = "Name of the Direct VPC Egress subnet for Cloud Run Gen2 ($0/mo fixed cost)"
  type        = string
  default     = "saas-cloud-run-egress"
}

variable "direct_egress_cidr" {
  description = "CIDR range for Cloud Run Direct VPC Egress subnet (/22 supports ~1,020 usable IPs)"
  type        = string
  default     = "10.20.0.0/22"
}

variable "enable_cloud_sql" {
  description = "Provision a private-IP Cloud SQL PostgreSQL 16 instance and Private Service Access peering (set false for $0/mo serverless apps using external Postgres such as Neon or Supabase)"
  type        = bool
  default     = true
}

variable "cloud_sql_instance_name" {
  description = "Name of the shared Cloud SQL PostgreSQL 16 instance"
  type        = string
  default     = "saas-shared-pg"
}

variable "db_disk_size_gb" {
  description = "Initial Cloud SQL SSD/HDD disk size in GB (>= 10; default 20 for production, 10 for starter)"
  type        = number
  default     = 20

  validation {
    condition     = var.db_disk_size_gb >= 10 && var.db_disk_size_gb == floor(var.db_disk_size_gb)
    error_message = "db_disk_size_gb must be an integer >= 10."
  }
}

variable "db_disk_type" {
  description = "Cloud SQL disk type ('PD_SSD' or 'PD_HDD')"
  type        = string
  default     = "PD_SSD"

  validation {
    condition     = contains(["PD_SSD", "PD_HDD"], var.db_disk_type)
    error_message = "db_disk_type must be 'PD_SSD' or 'PD_HDD'."
  }
}

variable "enable_db_pitr" {
  description = "Enable Cloud SQL point-in-time recovery with 7-day transaction log retention (set false for minimal-cost dev/starter tiers)"
  type        = bool
  default     = true
}

variable "high_availability_mode" {
  description = "false (launch): ZONAL db-custom-1-3840 (max_connections 200). true (scale): REGIONAL db-custom-2-8192 (max_connections 300)."
  type        = bool
  default     = false
}

variable "launch_db_tier" {
  description = "Cloud SQL machine tier when high_availability_mode is false"
  type        = string
  default     = "db-custom-1-3840"
}

variable "ha_db_tier" {
  description = "Cloud SQL machine tier when high_availability_mode is true"
  type        = string
  default     = "db-custom-2-8192"
}

variable "launch_db_max_connections" {
  description = "PostgreSQL max_connections flag when high_availability_mode is false"
  type        = number
  default     = 200
}

variable "ha_db_max_connections" {
  description = "PostgreSQL max_connections flag when high_availability_mode is true"
  type        = number
  default     = 300
}

variable "enable_deletion_protection" {
  description = "Protect the shared Cloud SQL PostgreSQL instance against accidental terraform destroy"
  type        = bool
  default     = true
}

variable "preprovisioned_databases" {
  description = "Optional pre-existing logical databases retained at foundation level (preserves legacy state with 0 destroys)"
  type        = set(string)
  default     = []
}

variable "github_owner" {
  description = "GitHub user or organization authorized in the Workload Identity Federation OIDC provider"
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9-]{0,38}$", var.github_owner))
    error_message = "github_owner must be a valid GitHub user or organization slug."
  }
}

variable "allowed_github_repositories" {
  description = "Optional explicit allowlist of owner/repo slugs permitted through the WIF OIDC provider (empty allows any repo under github_owner; individual deployer SAs remain repo+ref pinned)"
  type        = list(string)
  default     = []

  validation {
    condition = alltrue([
      for repo in var.allowed_github_repositories :
      can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", repo))
    ])
    error_message = "Every entry in allowed_github_repositories must match owner/repo format."
  }
}

variable "wif_pool_id" {
  description = "Workload Identity Pool ID for GitHub Actions OIDC"
  type        = string
  default     = "github-actions-pool"
}

variable "wif_provider_id" {
  description = "Workload Identity Pool Provider ID for GitHub Actions OIDC"
  type        = string
  default     = "github-oidc"
}

variable "enable_sdk_registries" {
  description = "Provision Artifact Registry Python/npm repositories and GCS Composer bucket for publishing SaaS Core SDKs (set false on customer app GCP projects)"
  type        = bool
  default     = true
}

variable "enable_firebase_apis" {
  description = "Enable Identity Platform (identitytoolkit.googleapis.com) and FCM (fcm.googleapis.com) APIs on this project (set false on customer app projects consuming hosted SaaS Core)"
  type        = bool
  default     = true
}

variable "python_sdk_repo_id" {
  description = "Artifact Registry Python repository ID for versioned Python SDK wheels"
  type        = string
  default     = "saascore-python"
}

variable "npm_sdk_repo_id" {
  description = "Artifact Registry npm repository ID for versioned Angular APF SDK packages"
  type        = string
  default     = "saascore-npm"
}

variable "composer_bucket_name" {
  description = "Private GCS bucket name for the static Composer v2 PHP SDK repository (defaults to <project_id>-composer-repo)"
  type        = string
  default     = ""
}

variable "sdk_publisher_service_account_emails" {
  description = "Service account emails granted write access to the SDK Python/npm Artifact Registry repos and GCS Composer bucket"
  type        = set(string)
  default     = []
}

variable "alert_notification_email" {
  description = "Shared email address for Cloud Monitoring and Billing Budget alerts (leave blank to skip creating channel)"
  type        = string
  default     = ""
}

variable "enable_monthly_budget" {
  description = "Provision a monthly GCP Billing Budget cap for this project"
  type        = bool
  default     = true
}

variable "billing_account_id" {
  description = "Optional GCP Billing Account ID (e.g. 01ABCD-234567-89EFGH); auto-discovered from google_project when omitted"
  type        = string
  default     = ""
}

variable "monthly_budget_amount_usd" {
  description = "Monthly GCP billing budget cap in USD"
  type        = number
  default     = 100

  validation {
    condition     = var.monthly_budget_amount_usd >= 0 && var.monthly_budget_amount_usd == floor(var.monthly_budget_amount_usd)
    error_message = "monthly_budget_amount_usd must be a non-negative integer USD amount."
  }
}

variable "budget_alert_thresholds" {
  description = "Fractional spend thresholds (0.5 = 50%, 0.8 = 80%, 1.0 = 100%) triggering billing budget alerts"
  type        = list(number)
  default     = [0.5, 0.8, 1.0]

  validation {
    condition     = length(var.budget_alert_thresholds) > 0 && alltrue([for t in var.budget_alert_thresholds : t > 0])
    error_message = "budget_alert_thresholds must contain positive numbers."
  }
}

variable "extra_apis" {
  description = "Additional GCP service APIs to enable on the project alongside the core foundation set"
  type        = set(string)
  default     = []
}

variable "enable_dockerhub_remote_repo" {
  description = "Provision a $0/mo Artifact Registry Docker Hub remote cache repository so private-IP VMs pull upstream images over Private Google Access with zero NAT or public IP"
  type        = bool
  default     = true
}

variable "dockerhub_remote_repo_id" {
  description = "Artifact Registry repository ID for the Docker Hub remote cache"
  type        = string
  default     = "dockerhub-remote"
}

variable "nonprod_redis_mode" {
  description = "Shared Layer 0 nonprod Redis mode: 'self_hosted' (default, $0/mo Always Free e2-micro with per-site Redis 7.2 ACLs), 'memorystore' (single-client managed BASIC 1 GiB only), or 'none'."
  type        = string
  default     = "self_hosted"

  validation {
    condition     = contains(["self_hosted", "memorystore", "none"], var.nonprod_redis_mode)
    error_message = "nonprod_redis_mode must be 'self_hosted', 'memorystore', or 'none'."
  }
}

variable "nonprod_redis_name_prefix" {
  description = "Resource name prefix for the shared Layer 0 nonprod Redis instance"
  type        = string
  default     = "saas-nonprod-redis"
}

variable "nonprod_redis_zone" {
  description = "Optional GCE zone for self_hosted shared nonprod Redis (defaults to '<region>-b')"
  type        = string
  default     = ""
}

variable "nonprod_redis_machine_type" {
  description = "GCE machine type for self_hosted shared nonprod Redis (e2-micro qualifies for GCP Always Free in us-east1)"
  type        = string
  default     = "e2-micro"
}

variable "nonprod_redis_boot_disk_size_gb" {
  description = "Boot disk size in GB for self_hosted shared nonprod Redis (10-30 GB pd-standard qualifies for Always Free)"
  type        = number
  default     = 10
}

variable "nonprod_redis_boot_disk_type" {
  description = "Boot disk type for self_hosted shared nonprod Redis ('pd-standard' required for Always Free)"
  type        = string
  default     = "pd-standard"
}

variable "nonprod_redis_maxmemory" {
  description = "Redis maxmemory cap for self_hosted shared nonprod Redis (leaves OS headroom on 1 GiB e2-micro)"
  type        = string
  default     = "512mb"
}

variable "nonprod_redis_docker_image_tag" {
  description = "Upstream Docker Hub image path/tag pulled via the Layer 0 Docker Hub remote repository (BSD-3 Redis 7.2)"
  type        = string
  default     = "library/redis:7.2-alpine"

  validation {
    condition     = can(regex("^[a-z0-9/_.:@-]+$", var.nonprod_redis_docker_image_tag))
    error_message = "nonprod_redis_docker_image_tag must be a valid Docker repository path and tag/digest without whitespace."
  }
}

variable "nonprod_redis_clients" {
  description = <<-EOT
    Per-site/env ACL clients provisioned on the shared Layer 0 nonprod Redis instance.
    When empty or nonprod_redis_mode = 'none', no shared nonprod Redis instance is created.
  EOT
  type = map(object({
    secret_id              = string
    username               = optional(string)
    key_prefixes           = list(string)
    read_only_key_prefixes = optional(list(string), [])
    channel_prefixes       = optional(list(string))
    channel_patterns       = optional(list(string), [])
    allow_lua              = optional(bool, true)
    allow_info             = optional(bool, false)
  }))
  default = {}

  validation {
    condition = alltrue([
      for _, c in var.nonprod_redis_clients : (
        alltrue([for p in c.read_only_key_prefixes : can(regex("^[A-Za-z0-9:_-]{2,128}$", p))])
        && alltrue([for ro in c.read_only_key_prefixes : !anytrue([for rw in c.key_prefixes : startswith(ro, rw)])])
        && alltrue([
          for pat in c.channel_patterns : (
            can(regex("^[A-Za-z0-9:_*-]{2,128}$", pat))
            && anytrue([
              for p in(c.channel_prefixes != null ? c.channel_prefixes : c.key_prefixes) : startswith(pat, p)
            ])
          )
        ])
      )
    ])
    error_message = "Every nonprod_redis_clients[*].read_only_key_prefixes entry must match ^[A-Za-z0-9:_-]{2,128}$ and must not overlap or start with any key_prefixes entry, and every channel_patterns entry must match ^[A-Za-z0-9:_*-]{2,128}$ and start with an effective channel_prefixes entry."
  }
}

variable "nonprod_redis_acl_sync_interval" {
  description = "Systemd timer cadence for zero-downtime Redis 7.2 ACL hot-reload on shared nonprod Redis (default 5m stays inside Secret Manager free tier)"
  type        = string
  default     = "5m"
}

variable "prod_redis_mode" {
  description = "Optional shared Layer 0 production Redis mode: 'none' (default, $0/mo until prod launch), 'self_hosted' (dedicated prod Redis 7.2 VM with per-site ACLs + zero-downtime ACL LOAD), or 'memorystore' (single-client managed Memorystore only)."
  type        = string
  default     = "none"

  validation {
    condition     = contains(["none", "self_hosted", "memorystore"], var.prod_redis_mode)
    error_message = "prod_redis_mode must be 'none', 'self_hosted', or 'memorystore'."
  }
}

variable "prod_redis_name_prefix" {
  description = "Resource name prefix for the optional shared Layer 0 production Redis instance (isolated from nonprod)"
  type        = string
  default     = "saas-prod-redis"
}

variable "prod_redis_zone" {
  description = "Optional GCE zone for self_hosted shared production Redis (defaults to '<region>-b')"
  type        = string
  default     = ""
}

variable "prod_redis_machine_type" {
  description = "GCE machine type for self_hosted shared production Redis (e2-micro = 1 GiB RAM, ~$6/mo; scale to e2-small at higher traffic)"
  type        = string
  default     = "e2-micro"
}

variable "prod_redis_boot_disk_size_gb" {
  description = "Boot disk size in GB for self_hosted shared production Redis"
  type        = number
  default     = 10
}

variable "prod_redis_boot_disk_type" {
  description = "Boot disk type for self_hosted shared production Redis"
  type        = string
  default     = "pd-standard"
}

variable "prod_redis_maxmemory" {
  description = "Redis maxmemory cap for self_hosted shared production Redis (leaves OS headroom on 1 GiB e2-micro)"
  type        = string
  default     = "512mb"
}

variable "prod_redis_container_memory_limit" {
  description = "Docker container memory ceiling for self_hosted shared production Redis"
  type        = string
  default     = "768m"
}

variable "prod_redis_acl_sync_interval" {
  description = "Systemd timer cadence for zero-downtime Redis 7.2 ACL hot-reload on shared production Redis"
  type        = string
  default     = "5m"
}

variable "prod_redis_docker_image_tag" {
  description = "Upstream Docker Hub image path/tag pulled via the Layer 0 Docker Hub remote repository for shared production Redis"
  type        = string
  default     = "library/redis:7.2-alpine"

  validation {
    condition     = can(regex("^[a-z0-9/_.:@-]+$", var.prod_redis_docker_image_tag))
    error_message = "prod_redis_docker_image_tag must be a valid Docker repository path and tag/digest without whitespace."
  }
}

variable "prod_redis_clients" {
  description = <<-EOT
    Per-site/env ACL clients provisioned on the optional shared Layer 0 production Redis instance.
    Active only when prod_redis_mode != 'none' and non-empty. Multi-client shared prod Redis requires
    prod_redis_mode = 'self_hosted' (Memorystore Basic/Standard lacks per-client ACL isolation).
  EOT
  type = map(object({
    secret_id              = string
    username               = optional(string)
    key_prefixes           = list(string)
    read_only_key_prefixes = optional(list(string), [])
    channel_prefixes       = optional(list(string))
    channel_patterns       = optional(list(string), [])
    allow_lua              = optional(bool, true)
    allow_info             = optional(bool, false)
  }))
  default = {}

  validation {
    condition = alltrue([
      for _, c in var.prod_redis_clients : (
        alltrue([for p in c.read_only_key_prefixes : can(regex("^[A-Za-z0-9:_-]{2,128}$", p))])
        && alltrue([for ro in c.read_only_key_prefixes : !anytrue([for rw in c.key_prefixes : startswith(ro, rw)])])
        && alltrue([
          for pat in c.channel_patterns : (
            can(regex("^[A-Za-z0-9:_*-]{2,128}$", pat))
            && anytrue([
              for p in(c.channel_prefixes != null ? c.channel_prefixes : c.key_prefixes) : startswith(pat, p)
            ])
          )
        ])
      )
    ])
    error_message = "Every prod_redis_clients[*].read_only_key_prefixes entry must match ^[A-Za-z0-9:_-]{2,128}$ and must not overlap key_prefixes, and every channel_patterns entry must match ^[A-Za-z0-9:_*-]{2,128}$ and start with an effective channel_prefixes entry."
  }
}
