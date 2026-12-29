variable "project_id" {
  description = "Google Cloud Project ID"
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.project_id))
    error_message = "project_id must be a valid GCP project ID (6-30 chars, lowercase letters, digits, and hyphens)."
  }
}

variable "region" {
  description = "GCP region where Cloud Run services and Cloud Scheduler jobs are deployed"
  type        = string
  default     = "us-east1"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]*[a-z0-9]$", var.region))
    error_message = "region must be a valid GCP region identifier (lowercase letters, digits, and hyphens)."
  }
}

variable "app_name" {
  description = "Logical application prefix for display names (e.g. saascore, app-web)"
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z0-9][a-zA-Z0-9_-]*$", var.app_name))
    error_message = "app_name must start with an alphanumeric character and contain only letters, digits, hyphens, or underscores."
  }
}

variable "notification_channel_ids" {
  description = "List of Cloud Monitoring notification channel resource names (from foundation.alert_notification_channel_id)"
  type        = list(string)
  default     = []
}

variable "uptime_checks" {
  description = "Public HTTPS /health endpoints to monitor with Cloud Monitoring Uptime Checks"
  type = map(object({
    host               = string
    path               = optional(string, "/health")
    display_name       = optional(string, "")
    headers            = optional(map(string), {})
    period             = optional(string, "300s")
    timeout            = optional(string, "10s")
    expected_substring = optional(string, "")
  }))
  default = {}
}

variable "cloud_run_services" {
  description = "Cloud Run v2 services monitored for 5xx error ratio (> 2% over 5m), p95 latency regression, and optional HTTP 429 rate-limit / 401+403 auth-abuse bursts"
  type = map(object({
    service_name             = string
    display_name             = optional(string, "")
    error_ratio_threshold    = optional(number, 0.02)
    latency_p95_ms_threshold = optional(number, 3000)
    enable_p95_latency_alert = optional(bool, true)
    enable_429_alert         = optional(bool, false)
    rate_limit_429_threshold = optional(number, 10)
    rate_limit_429_duration  = optional(string, "300s")
    rate_limit_429_severity  = optional(string, "WARNING")
    enable_auth_error_alert  = optional(bool, false)
    auth_error_threshold     = optional(number, 25)
    auth_error_duration      = optional(string, "300s")
    auth_error_severity      = optional(string, "WARNING")
  }))
  default = {}

  validation {
    condition = alltrue([
      for s in values(var.cloud_run_services) :
      s.rate_limit_429_threshold >= 1 && floor(s.rate_limit_429_threshold) == s.rate_limit_429_threshold &&
      s.auth_error_threshold >= 1 && floor(s.auth_error_threshold) == s.auth_error_threshold
    ])
    error_message = "cloud_run_services rate_limit_429_threshold and auth_error_threshold must be integers >= 1."
  }

  validation {
    condition = alltrue([
      for s in values(var.cloud_run_services) :
      contains(["WARNING", "ERROR", "CRITICAL"], s.rate_limit_429_severity) &&
      contains(["WARNING", "ERROR", "CRITICAL"], s.auth_error_severity)
    ])
    error_message = "cloud_run_services rate_limit_429_severity and auth_error_severity must be one of WARNING, ERROR, or CRITICAL."
  }

  validation {
    condition = alltrue([
      for s in values(var.cloud_run_services) :
      (can(regex("^[0-9]+s$", s.rate_limit_429_duration)) ? tonumber(trimsuffix(s.rate_limit_429_duration, "s")) >= 60 : false) &&
      (can(regex("^[0-9]+s$", s.auth_error_duration)) ? tonumber(trimsuffix(s.auth_error_duration, "s")) >= 60 : false)
    ])
    error_message = "cloud_run_services rate_limit_429_duration and auth_error_duration must match ^[0-9]+s$ and be >= 60s."
  }
}

variable "cloud_scheduler_jobs" {
  description = "Cloud Scheduler jobs monitored for non-2xx attempt failures"
  type = map(object({
    job_name     = string
    display_name = optional(string, "")
  }))
  default = {}
}

variable "cloud_sql_instance_name" {
  description = "Optional Cloud SQL instance name (set once at foundation/control-plane level to monitor CPU, Disk, and Connections > 80%)"
  type        = string
  default     = null

  validation {
    condition     = var.cloud_sql_instance_name == null ? true : trimspace(var.cloud_sql_instance_name) == "" ? true : can(regex("^[a-z]([a-z0-9-]*[a-z0-9])?$", trimspace(var.cloud_sql_instance_name)))
    error_message = "cloud_sql_instance_name must be null, empty, or a valid Cloud SQL instance name (lowercase letters, digits, and hyphens)."
  }
}

variable "db_max_connections" {
  description = "Configured PostgreSQL max_connections for computing the 80% connection alert threshold"
  type        = number
  default     = 200
}

# ==============================================================================
# Layer 1 Opt-In Operational Traits (Product-Agnostic)
# ==============================================================================
variable "worker_fleets" {
  description = "Opt-in managed worker fleets emitting `saas.worker.capacity` structured JSON heartbeats"
  type = map(object({
    service_name          = string
    display_name          = optional(string, "")
    fleet_name            = optional(string, "default")
    zero_active_severity  = optional(string, "WARNING")
    zero_active_duration  = optional(string, "300s")
    zero_active_threshold = optional(number, 3)
    gap_severity          = optional(string, "ERROR")
    gap_duration          = optional(string, "180s")
    gap_threshold         = optional(number, 2)
    error_severity        = optional(string, "WARNING")
    error_duration        = optional(string, "180s")
    error_threshold       = optional(number, 3)
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.worker_fleets) : trimspace(k) != ""]) && length(distinct([for k in keys(var.worker_fleets) : replace(lower(k), "/[^a-z0-9_]/", "_")])) == length(var.worker_fleets)
    error_message = "worker_fleets keys must be non-empty and remain unique after metric-ID normalization (lowercase, non-[a-z0-9_] replaced with '_')."
  }

  validation {
    condition = alltrue([
      for f in values(var.worker_fleets) :
      can(regex("^[a-z]([a-z0-9-]*[a-z0-9])?$", f.service_name)) &&
      can(regex("^[A-Za-z0-9_.:/-]{1,64}$", f.fleet_name))
    ])
    error_message = "worker_fleets service_name must be a valid Cloud Run service name and fleet_name must match ^[A-Za-z0-9_.:/-]{1,64}$."
  }

  validation {
    condition = alltrue([
      for f in values(var.worker_fleets) :
      f.zero_active_threshold >= 1 && floor(f.zero_active_threshold) == f.zero_active_threshold &&
      f.gap_threshold >= 1 && floor(f.gap_threshold) == f.gap_threshold &&
      f.error_threshold >= 1 && floor(f.error_threshold) == f.error_threshold
    ])
    error_message = "worker_fleets thresholds (zero_active_threshold, gap_threshold, error_threshold) must be integers >= 1."
  }

  validation {
    condition = alltrue([
      for f in values(var.worker_fleets) :
      contains(["WARNING", "ERROR", "CRITICAL"], f.zero_active_severity) &&
      contains(["WARNING", "ERROR", "CRITICAL"], f.gap_severity) &&
      contains(["WARNING", "ERROR", "CRITICAL"], f.error_severity)
    ])
    error_message = "worker_fleets severities must be one of WARNING, ERROR, or CRITICAL."
  }

  validation {
    condition = alltrue([
      for f in values(var.worker_fleets) :
      (can(regex("^[0-9]+s$", f.zero_active_duration)) ? tonumber(trimsuffix(f.zero_active_duration, "s")) >= 60 : false) &&
      (can(regex("^[0-9]+s$", f.gap_duration)) ? tonumber(trimsuffix(f.gap_duration, "s")) >= 60 : false) &&
      (can(regex("^[0-9]+s$", f.error_duration)) ? tonumber(trimsuffix(f.error_duration, "s")) >= 60 : false)
    ])
    error_message = "worker_fleets durations must match ^[0-9]+s$ and be >= 60s."
  }
}

variable "cron_services" {
  description = "Opt-in Cloud Run services emitting `saas.cron.result` structured JSON logs"
  type = map(object({
    service_name = string
    display_name = optional(string, "")
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.cron_services) : trimspace(k) != ""]) && length(distinct([for k in keys(var.cron_services) : replace(lower(k), "/[^a-z0-9_]/", "_")])) == length(var.cron_services)
    error_message = "cron_services keys must be non-empty and remain unique after metric-ID normalization (lowercase, non-[a-z0-9_] replaced with '_')."
  }

  validation {
    condition     = alltrue([for c in values(var.cron_services) : can(regex("^[a-z]([a-z0-9-]*[a-z0-9])?$", c.service_name))])
    error_message = "cron_services service_name must be a valid Cloud Run service name."
  }
}

variable "health_check_alerts" {
  description = "Opt-in services emitting exception-first `saas.health_check` structured JSON events"
  type = map(object({
    service_name      = string
    display_name      = optional(string, "")
    check_keys        = optional(list(string), [])
    severity          = optional(string, "WARNING")
    failure_threshold = optional(number, 3)
    duration          = optional(string, "300s")
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.health_check_alerts) : trimspace(k) != ""]) && length(distinct([for k in keys(var.health_check_alerts) : replace(lower(k), "/[^a-z0-9_]/", "_")])) == length(var.health_check_alerts)
    error_message = "health_check_alerts keys must be non-empty and remain unique after metric-ID normalization (lowercase, non-[a-z0-9_] replaced with '_')."
  }

  validation {
    condition = alltrue([
      for h in values(var.health_check_alerts) :
      can(regex("^[a-z]([a-z0-9-]*[a-z0-9])?$", h.service_name)) &&
      alltrue([
        for ck in h.check_keys :
        ck != null ? (trimspace(ck) == "" ? true : can(regex("^[A-Za-z0-9_.:/-]{1,128}$", trimspace(ck)))) : false
      ])
    ])
    error_message = "health_check_alerts service_name must be a valid Cloud Run service name and check_keys entries must be non-null strings that are empty or match ^[A-Za-z0-9_.:/-]{1,128}$."
  }

  validation {
    condition     = alltrue([for h in values(var.health_check_alerts) : h.failure_threshold >= 1 && floor(h.failure_threshold) == h.failure_threshold])
    error_message = "health_check_alerts failure_threshold must be an integer >= 1."
  }

  validation {
    condition     = alltrue([for h in values(var.health_check_alerts) : contains(["WARNING", "ERROR", "CRITICAL"], h.severity)])
    error_message = "health_check_alerts severity must be one of WARNING, ERROR, or CRITICAL."
  }

  validation {
    condition = alltrue([
      for h in values(var.health_check_alerts) :
      can(regex("^[0-9]+s$", h.duration)) ? tonumber(trimsuffix(h.duration, "s")) >= 60 : false
    ])
    error_message = "health_check_alerts duration must match ^[0-9]+s$ and be >= 60s."
  }
}

variable "cloud_tasks_queues" {
  description = "Opt-in Cloud Tasks queues monitored for backlog depth saturation"
  type = map(object({
    queue_name      = string
    display_name    = optional(string, "")
    depth_threshold = optional(number, 100)
    duration        = optional(string, "300s")
    severity        = optional(string, "WARNING")
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.cloud_tasks_queues) : trimspace(k) != ""]) && length(distinct([for k in keys(var.cloud_tasks_queues) : replace(lower(k), "/[^a-z0-9_]/", "_")])) == length(var.cloud_tasks_queues)
    error_message = "cloud_tasks_queues keys must be non-empty and remain unique after normalization (lowercase, non-[a-z0-9_] replaced with '_')."
  }

  validation {
    condition     = alltrue([for q in values(var.cloud_tasks_queues) : can(regex("^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?$", q.queue_name))])
    error_message = "cloud_tasks_queues queue_name must be a valid Cloud Tasks queue identifier."
  }

  validation {
    condition     = alltrue([for q in values(var.cloud_tasks_queues) : q.depth_threshold >= 1 && floor(q.depth_threshold) == q.depth_threshold])
    error_message = "cloud_tasks_queues depth_threshold must be an integer >= 1."
  }

  validation {
    condition     = alltrue([for q in values(var.cloud_tasks_queues) : contains(["WARNING", "ERROR", "CRITICAL"], q.severity)])
    error_message = "cloud_tasks_queues severity must be one of WARNING, ERROR, or CRITICAL."
  }

  validation {
    condition = alltrue([
      for q in values(var.cloud_tasks_queues) :
      can(regex("^[0-9]+s$", q.duration)) ? tonumber(trimsuffix(q.duration, "s")) >= 60 : false
    ])
    error_message = "cloud_tasks_queues duration must match ^[0-9]+s$ and be >= 60s."
  }
}

variable "task_services" {
  description = "Opt-in Cloud Run services emitting `saas.job.result` structured JSON logs for discrete async/background job executions"
  type = map(object({
    service_name             = string
    display_name             = optional(string, "")
    job_types                = optional(list(string), [])
    track_llm_invocations    = optional(bool, false)
    error_threshold          = optional(number, 3)
    error_duration           = optional(string, "300s")
    error_severity           = optional(string, "ERROR")
    degraded_threshold       = optional(number, 5)
    degraded_duration        = optional(string, "300s")
    degraded_severity        = optional(string, "WARNING")
    enable_p95_latency_alert = optional(bool, false)
    latency_p95_ms_threshold = optional(number, 30000)
    latency_duration         = optional(string, "300s")
    latency_severity         = optional(string, "WARNING")
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.task_services) : trimspace(k) != ""]) && length(distinct([for k in keys(var.task_services) : replace(lower(k), "/[^a-z0-9_]/", "_")])) == length(var.task_services)
    error_message = "task_services keys must be non-empty and remain unique after metric-ID normalization (lowercase, non-[a-z0-9_] replaced with '_')."
  }

  validation {
    condition = alltrue([
      for t in values(var.task_services) :
      can(regex("^[a-z]([a-z0-9-]*[a-z0-9])?$", t.service_name)) &&
      alltrue([
        for jt in t.job_types :
        jt != null ? (trimspace(jt) == "" ? true : can(regex("^[A-Za-z0-9_.:/-]{1,128}$", trimspace(jt)))) : false
      ])
    ])
    error_message = "task_services service_name must be a valid Cloud Run service name and job_types entries must be non-null strings that are empty or match ^[A-Za-z0-9_.:/-]{1,128}$."
  }

  validation {
    condition = alltrue([
      for t in values(var.task_services) :
      t.error_threshold >= 1 && floor(t.error_threshold) == t.error_threshold &&
      t.degraded_threshold >= 1 && floor(t.degraded_threshold) == t.degraded_threshold &&
      t.latency_p95_ms_threshold > 0
    ])
    error_message = "task_services error_threshold and degraded_threshold must be integers >= 1, and latency_p95_ms_threshold must be > 0."
  }

  validation {
    condition = alltrue([
      for t in values(var.task_services) :
      contains(["WARNING", "ERROR", "CRITICAL"], t.error_severity) &&
      contains(["WARNING", "ERROR", "CRITICAL"], t.degraded_severity) &&
      contains(["WARNING", "ERROR", "CRITICAL"], t.latency_severity)
    ])
    error_message = "task_services severities must be one of WARNING, ERROR, or CRITICAL."
  }

  validation {
    condition = alltrue([
      for t in values(var.task_services) :
      (can(regex("^[0-9]+s$", t.error_duration)) ? tonumber(trimsuffix(t.error_duration, "s")) >= 60 : false) &&
      (can(regex("^[0-9]+s$", t.degraded_duration)) ? tonumber(trimsuffix(t.degraded_duration, "s")) >= 60 : false) &&
      (can(regex("^[0-9]+s$", t.latency_duration)) ? tonumber(trimsuffix(t.latency_duration, "s")) >= 60 : false)
    ])
    error_message = "task_services durations must match ^[0-9]+s$ and be >= 60s."
  }
}

variable "enable_default_task_xray" {
  description = "When true and task_services is non-empty, auto-generates standard VALUE_ONLY X-Ray filters and Cloud Logging logsPanel streams for saas.job.result and saas.health_check"
  type        = bool
  default     = true
}

# ==============================================================================
# Layer 2 Declarative Health & Interactive X-Ray Dashboard
# ==============================================================================
variable "enable_health_dashboard" {
  description = "When true, provisions a Cloud Monitoring mosaic dashboard combining Layer 1 traits and Layer 2 X-Ray panels"
  type        = bool
  default     = false
}

variable "dashboard_display_name" {
  description = "Display name for the generated Cloud Monitoring Health & X-Ray dashboard"
  type        = string
  default     = ""
}

variable "dashboard_cloud_run_services" {
  description = "Optional list of Cloud Run service names charted on the dashboard (independent of alert policies)"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for s in var.dashboard_cloud_run_services : can(regex("^[a-z]([a-z0-9-]*[a-z0-9])?$", s))])
    error_message = "dashboard_cloud_run_services entries must be valid Cloud Run service names."
  }
}

variable "dashboard_cloud_sql_instance_name" {
  description = "Optional Cloud SQL instance name charted on the dashboard without creating duplicate alert policies"
  type        = string
  default     = null

  validation {
    condition     = var.dashboard_cloud_sql_instance_name == null ? true : trimspace(var.dashboard_cloud_sql_instance_name) == "" ? true : can(regex("^[a-z]([a-z0-9-]*[a-z0-9])?$", trimspace(var.dashboard_cloud_sql_instance_name)))
    error_message = "dashboard_cloud_sql_instance_name must be null, empty, or a valid Cloud SQL instance name (lowercase letters, digits, and hyphens)."
  }
}

variable "xray_filters" {
  description = "Declarative VALUE_ONLY template variables exposed in the dashboard filter bar for interactive drill-down"
  type = list(object({
    variable      = string
    default_value = optional(string, "")
  }))
  default = []

  validation {
    condition     = alltrue([for f in var.xray_filters : can(regex("^[a-zA-Z_][a-zA-Z0-9_]*$", f.variable))])
    error_message = "xray_filters variable names must match ^[a-zA-Z_][a-zA-Z0-9_]*$."
  }
}

variable "xray_guide_markdown" {
  description = "Optional markdown quick-guide displayed above embedded X-Ray logsPanel widgets"
  type        = string
  default     = ""
}

variable "xray_log_streams" {
  description = "Declarative Cloud Logging logsPanel widgets rendered in the dashboard X-Ray section"
  type = list(object({
    title  = string
    filter = string
    width  = optional(number, 48)
    height = optional(number, 16)
  }))
  default = []

  validation {
    condition = alltrue([
      for s in var.xray_log_streams :
      s.width >= 1 && s.width <= 48 && floor(s.width) == s.width &&
      s.height >= 1 && floor(s.height) == s.height
    ])
    error_message = "xray_log_streams width must be an integer in 1..48 and height must be an integer >= 1."
  }
}

variable "extra_dashboard_tiles" {
  description = "Optional escape hatch for additional product-specific mosaicLayout tiles appended after built-in sections. Provide relative 0-based yPos values; the module automatically shifts each tile by output.dashboard_next_y."
  type        = list(any)
  default     = []
}
