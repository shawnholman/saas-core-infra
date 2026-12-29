variable "project_id" {
  description = "Google Cloud Project ID hosting this Redis workload"
  type        = string

  validation {
    condition     = length(trimspace(var.project_id)) > 0
    error_message = "project_id must be non-empty."
  }
}

variable "region" {
  description = "Primary GCP region (us-east1 is an Always Free e2-micro region)"
  type        = string
  default     = "us-east1"
}

variable "zone" {
  description = "Optional GCE zone for self_hosted mode (defaults to '<region>-b')"
  type        = string
  default     = ""
}

variable "name_prefix" {
  description = "Short DNS/IAM-safe resource name prefix (e.g. 'saas-nonprod-redis', 'app-prod-redis')"
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,35}[a-z0-9]$", var.name_prefix))
    error_message = "name_prefix must be 3-37 lowercase alphanumeric/hyphen characters starting with a letter and ending with a letter or digit."
  }
}

variable "redis_mode" {
  description = "Backing Redis runtime: 'memorystore' (managed GCP Memorystore for Redis 7.2, enterprise prod default) or 'self_hosted' (private-IP Container-Optimized OS GCE VM with per-client Redis 7.2 ACLs)."
  type        = string
  default     = "memorystore"

  validation {
    condition     = contains(["memorystore", "self_hosted"], var.redis_mode)
    error_message = "redis_mode must be 'memorystore' or 'self_hosted'."
  }
}

variable "vpc_id" {
  description = "Shared VPC network self_link or ID for Private Service Access (memorystore) and VPC firewalling (self_hosted)"
  type        = string
}

variable "subnetwork_id" {
  description = "Subnetwork self_link or ID with Private Google Access enabled (required when redis_mode = 'self_hosted')"
  type        = string
  default     = ""
}

variable "allowed_source_cidrs" {
  description = "CIDR ranges permitted to reach TCP 6379 on the self_hosted Redis VM (defaults to Cloud Run Direct VPC Egress subnet)"
  type        = list(string)
  default     = ["10.20.0.0/22"]

  validation {
    condition     = length(var.allowed_source_cidrs) > 0 && alltrue([for c in var.allowed_source_cidrs : can(cidrhost(c, 0))])
    error_message = "allowed_source_cidrs must contain at least one valid IPv4 CIDR block."
  }
}

variable "high_availability_mode" {
  description = "Memorystore only: false -> BASIC 1 GiB (~$36/mo); true -> STANDARD_HA 2 GiB (~$93/mo). Changing tier is ForceNew."
  type        = bool
  default     = false
}

variable "memory_size_gb" {
  description = "Optional Memorystore memory size in GiB (defaults to 2 when high_availability_mode = true, else 1)"
  type        = number
  default     = null

  validation {
    condition     = var.memory_size_gb == null || (var.memory_size_gb >= 1 && var.memory_size_gb <= 300)
    error_message = "memory_size_gb must be null or between 1 and 300."
  }
}

variable "redis_version" {
  description = "Memorystore Redis engine version"
  type        = string
  default     = "REDIS_7_2"
}

variable "auth_enabled" {
  description = "Memorystore only: require AUTH string authentication on all connections (recommended true)"
  type        = bool
  default     = true
}

variable "machine_type" {
  description = "Self-hosted mode only: GCE machine type (e2-micro qualifies for GCP Always Free in us-east1/us-central1/us-west1)"
  type        = string
  default     = "e2-micro"
}

variable "boot_disk_size_gb" {
  description = "Self-hosted mode only: GCE boot disk size in GB (10-30 GB pd-standard qualifies for Always Free)"
  type        = number
  default     = 10

  validation {
    condition     = var.boot_disk_size_gb >= 10 && var.boot_disk_size_gb <= 100
    error_message = "boot_disk_size_gb must be between 10 and 100."
  }
}

variable "boot_disk_type" {
  description = "Self-hosted mode only: GCE boot disk type ('pd-standard' required for Always Free tier)"
  type        = string
  default     = "pd-standard"

  validation {
    condition     = contains(["pd-standard", "pd-balanced", "pd-ssd"], var.boot_disk_type)
    error_message = "boot_disk_type must be 'pd-standard', 'pd-balanced', or 'pd-ssd'."
  }
}

variable "docker_image" {
  description = "Self-hosted mode only: full Artifact Registry image URI for Redis 7.2 (e.g. us-east1-docker.pkg.dev/<project>/dockerhub-remote/library/redis:7.2-alpine)"
  type        = string
  default     = ""
}

variable "docker_registry_repo_name" {
  description = "Self-hosted mode only: optional Artifact Registry repository ID to grant roles/artifactregistry.reader to the Redis VM service account"
  type        = string
  default     = ""
}

variable "docker_registry_repo_location" {
  description = "Self-hosted mode only: location of docker_registry_repo_name (defaults to var.region)"
  type        = string
  default     = ""
}

variable "service_account_id" {
  description = "Self-hosted mode only: optional 6-30 char GCE VM service account ID override"
  type        = string
  default     = ""
}

variable "maxmemory" {
  description = "Self-hosted mode only: Redis maxmemory cap leaving OS headroom on the VM (e.g. '512mb' on 1 GiB e2-micro)"
  type        = string
  default     = "512mb"

  validation {
    condition     = can(regex("^[1-9][0-9]*(mb|gb)$", var.maxmemory))
    error_message = "maxmemory must match ^[1-9][0-9]*(mb|gb)$ (e.g. '512mb' or '1gb')."
  }
}

variable "maxmemory_policy" {
  description = "Self-hosted mode only: Redis eviction policy"
  type        = string
  default     = "allkeys-lru"

  validation {
    condition = contains([
      "volatile-lru",
      "allkeys-lru",
      "volatile-lfu",
      "allkeys-lfu",
      "volatile-random",
      "allkeys-random",
      "volatile-ttl",
      "noeviction",
    ], var.maxmemory_policy)
    error_message = "maxmemory_policy must be a valid Redis maxmemory eviction policy."
  }
}

variable "container_memory_limit" {
  description = "Self-hosted mode only: Docker container memory ceiling (e.g. '640m' on 1 GiB e2-micro)"
  type        = string
  default     = "640m"

  validation {
    condition     = can(regex("^[1-9][0-9]*(m|g)$", var.container_memory_limit))
    error_message = "container_memory_limit must match ^[1-9][0-9]*(m|g)$ (e.g. '640m')."
  }
}

variable "acl_sync_interval" {
  description = "Self-hosted mode only: systemd timer cadence for zero-downtime Secret Manager ACL hot-reload via Redis ACL LOAD (5m = ~8,640 accesses/mo, inside GCP Secret Manager's 10k/mo free tier)"
  type        = string
  default     = "5m"

  validation {
    condition     = can(regex("^[1-9][0-9]*(s|m|h)$", var.acl_sync_interval))
    error_message = "acl_sync_interval must match ^[1-9][0-9]*(s|m|h)$ (e.g. '5m', '60s')."
  }
}

variable "acl_clients" {
  description = <<-EOT
    Per-client Redis URL secrets and (in self_hosted mode) Redis 7.2 ACL isolation rules.
    Each entry provisions a dedicated Secret Manager secret containing that client's authenticated
    REDIS_URL. In self_hosted mode, `user default off` is enforced and every client receives its own
    ACL username/password restricted strictly to its declared key_prefixes, channel_prefixes, and
    explicit PSUBSCRIBE channel_patterns.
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

  validation {
    condition = length(var.acl_clients) > 0 && alltrue([
      for k, c in var.acl_clients : (
        can(regex("^[a-z][a-z0-9_-]{1,31}$", k))
        && can(regex("^[A-Za-z0-9_-]{1,255}$", c.secret_id))
        && (c.username == null || (can(regex("^[a-z][a-z0-9_-]{1,31}$", c.username)) && lower(c.username) != "default"))
        && lower(k) != "default"
        && length(c.key_prefixes) > 0
        && alltrue([for p in c.key_prefixes : can(regex("^[A-Za-z0-9:_-]{2,128}$", p))])
        && alltrue([for p in c.read_only_key_prefixes : can(regex("^[A-Za-z0-9:_-]{2,128}$", p))])
        && alltrue([for ro in c.read_only_key_prefixes : !anytrue([for rw in c.key_prefixes : startswith(ro, rw)])])
        && (c.channel_prefixes == null || alltrue([for p in c.channel_prefixes : can(regex("^[A-Za-z0-9:_-]{2,128}$", p))]))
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
    error_message = "acl_clients must be non-empty; keys/usernames must match ^[a-z][a-z0-9_-]{1,31}$ and never be 'default'; key_prefixes/read_only_key_prefixes/channel_prefixes must contain only [A-Za-z0-9:_-]; read_only_key_prefixes must not overlap or start with any key_prefixes entry; channel_patterns must match ^[A-Za-z0-9:_*-]{2,128}$ and start with an effective channel_prefixes entry."
  }
}

variable "labels" {
  description = "Optional GCP resource labels applied to Redis resources"
  type        = map(string)
  default     = {}
}
