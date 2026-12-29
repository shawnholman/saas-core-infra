variable "project_id" {
  description = "Google Cloud Project ID"
  type        = string
}

variable "location" {
  description = "GCP region hosting the Cloud Run v2 service"
  type        = string
}

variable "name" {
  description = "Cloud Run v2 service name"
  type        = string
}

variable "ingress" {
  description = "Cloud Run v2 ingress setting (e.g. INGRESS_TRAFFIC_ALL, INGRESS_TRAFFIC_INTERNAL_ONLY)"
  type        = string
  default     = "INGRESS_TRAFFIC_ALL"
}

variable "labels" {
  description = "Resource labels applied to the Cloud Run v2 service"
  type        = map(string)
  default     = {}
}

variable "service_account_email" {
  description = "Runtime workload service account email"
  type        = string
}

variable "image" {
  description = "Container image URI"
  type        = string
}

variable "command" {
  description = "Optional container entrypoint override"
  type        = list(string)
  default     = []
}

variable "args" {
  description = "Optional container arguments override"
  type        = list(string)
  default     = []
}

variable "port" {
  description = "Container HTTP port"
  type        = number
  default     = 8080
}

variable "cpu" {
  description = "Container CPU limit"
  type        = string
  default     = "1"
}

variable "memory" {
  description = "Container memory limit"
  type        = string
  default     = "512Mi"
}

variable "cpu_idle" {
  description = "Throttle CPU between requests (true = request-based billing)"
  type        = bool
  default     = true
}

variable "startup_cpu_boost" {
  description = "Temporarily boost CPU during cold-start"
  type        = bool
  default     = true
}

variable "timeout" {
  description = "Maximum request timeout duration"
  type        = string
  default     = "300s"
}

variable "concurrency" {
  description = "Maximum concurrent requests per container instance"
  type        = number
  default     = 80
}

variable "session_affinity" {
  description = "Enable Cloud Run session affinity"
  type        = bool
  default     = false
}

variable "min_instance_count" {
  description = "Minimum warm Cloud Run instances"
  type        = number
  default     = 0
}

variable "max_instance_count" {
  description = "Maximum Cloud Run instances"
  type        = number
  default     = 2
}

variable "attach_vpc" {
  description = "Attach Direct VPC Egress network interface"
  type        = bool
  default     = true
}

variable "vpc_network" {
  description = "VPC network ID for Direct VPC Egress"
  type        = string
  default     = ""
}

variable "vpc_subnetwork" {
  description = "Direct VPC Egress subnetwork ID"
  type        = string
  default     = ""
}

variable "vpc_egress" {
  description = "Direct VPC Egress routing mode"
  type        = string
  default     = "PRIVATE_RANGES_ONLY"
}

variable "gcs_volumes" {
  description = "Resolved GCS FUSE volume definitions mounted into the container"
  type = list(object({
    name       = string
    bucket     = string
    mount_path = string
    read_only  = bool
  }))
  default = []
}

variable "startup_probe_path" {
  description = "HTTP GET path for container startup probe (blank disables probe)"
  type        = string
  default     = "/health"
}

variable "liveness_probe_path" {
  description = "HTTP GET path for container liveness probe (blank disables probe)"
  type        = string
  default     = "/health"
}

variable "env_vars" {
  description = "Plaintext container environment variables"
  type        = map(string)
  default     = {}
}

variable "secret_env_vars" {
  description = "Secret Manager environment variable bindings (ENV_NAME => secret_id)"
  type        = map(string)
  default     = {}
}
