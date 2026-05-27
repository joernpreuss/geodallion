terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

variable "aws_region" {
  description = "AWS region for all resources"
  type        = string
  default     = "eu-central-1"
}

variable "expected_aws_account_id" {
  description = "AWS account this configuration is intended for. The S3 bucket's precondition fails if the active profile resolves to a different account — prevents accidental cross-account applies, especially with prevent_destroy enabled."
  type        = string
}

# AWS

provider "aws" {
  region = var.aws_region
}

data "aws_caller_identity" "current" {}

# S3 raw bucket
#
# Holds the raw inputs (OpenStreetMap PBF / Overpass JSON / SRTM tiles)
# that the Bronze transform reads. Hardened per ADR-0005.
# Guarded against accidental destruction per ADR-0006.
# Naming includes "dev" as an environment marker — bucket names are immutable,
# so multi-environment support would refactor to a variable + per-env state.

resource "aws_s3_bucket" "raw" {
  bucket = "geodallion-dev-raw-${data.aws_caller_identity.current.account_id}"

  tags = {
    Project     = "geodallion"
    Environment = "dev"
    ManagedBy   = "terraform"
  }

  lifecycle {
    prevent_destroy = true

    precondition {
      condition     = data.aws_caller_identity.current.account_id == var.expected_aws_account_id
      error_message = "Active AWS account doesn't match var.expected_aws_account_id — refusing to touch resources in the wrong account."
    }
  }
}

resource "aws_s3_bucket_versioning" "raw" {
  bucket = aws_s3_bucket.raw.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "raw" {
  bucket = aws_s3_bucket.raw.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "raw" {
  bucket = aws_s3_bucket.raw.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "raw" {
  bucket = aws_s3_bucket.raw.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_policy" "raw_tls_only" {
  bucket = aws_s3_bucket.raw.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.raw.arn,
          "${aws_s3_bucket.raw.arn}/*",
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      }
    ]
  })
}

resource "aws_s3_bucket_lifecycle_configuration" "raw" {
  bucket = aws_s3_bucket.raw.id

  rule {
    id     = "expire-noncurrent-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    expiration {
      expired_object_delete_marker = true
    }
  }

  rule {
    id     = "abort-incomplete-multipart"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  # Lifecycle rules referencing noncurrent versions require versioning
  # to be applied first; without this, the first `terraform apply` can
  # race and fail (a second apply then succeeds).
  depends_on = [aws_s3_bucket_versioning.raw]
}

output "raw_bucket_name" {
  description = "Name of the raw S3 bucket"
  value       = aws_s3_bucket.raw.bucket
}

output "raw_bucket_arn" {
  description = "ARN of the raw S3 bucket"
  value       = aws_s3_bucket.raw.arn
}
