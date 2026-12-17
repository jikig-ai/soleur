output "bucket_name" {
  value       = cloudflare_r2_bucket.cla_evidence.name
  description = "R2 bucket name."
}

output "bucket_endpoint" {
  value       = "${var.r2_s3_endpoint}/${cloudflare_r2_bucket.cla_evidence.name}"
  description = "S3-compatible endpoint URL for the bucket."
}
