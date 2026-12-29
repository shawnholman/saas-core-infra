output "id" {
  description = "Cloud Run v2 service resource ID"
  value       = google_cloud_run_v2_service.this.id
}

output "project" {
  description = "GCP project hosting the Cloud Run v2 service"
  value       = google_cloud_run_v2_service.this.project
}

output "location" {
  description = "GCP region hosting the Cloud Run v2 service"
  value       = google_cloud_run_v2_service.this.location
}

output "name" {
  description = "Cloud Run v2 service name"
  value       = google_cloud_run_v2_service.this.name
}

output "uri" {
  description = "Cloud Run v2 default *.run.app URI"
  value       = google_cloud_run_v2_service.this.uri
}
