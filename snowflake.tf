# ============================================================================
# Snowflake provider — Programmatic Access Token (PAT) auth
# ============================================================================
#
# Token from var.snowflake_token (sourced from terraform.tfvars). PAT is
# generated in Snowsight via:
#   ALTER USER <user> ADD PROGRAMMATIC ACCESS TOKEN tf_geodallion DAYS_TO_EXPIRY=60;
# A linked Network Policy is required; PAT without one fails on first plan
# with Snowflake error 390432.
#
# Role ACCOUNTADMIN covers all DDL we need (warehouse, db, schema, role,
# grants, storage integration). Least-privilege role-per-resource is polish.
#
# preview_features_enabled — storage_integration / file_format / stage / table
# resources are still in the preview surface as of provider 2.15. The flag
# should be revisited on each provider bump.

provider "snowflake" {
  organization_name = var.snowflake_organization_name
  account_name      = var.snowflake_account_name
  user              = var.snowflake_user
  role              = var.snowflake_role
  authenticator     = "PROGRAMMATIC_ACCESS_TOKEN"
  token             = var.snowflake_token
  preview_features_enabled = [
    "snowflake_file_format_resource",
    "snowflake_stage_resource",
    "snowflake_storage_integration_aws_resource",
    "snowflake_table_resource",
  ]
}

# ============================================================================
# Cross-resource locals
# ============================================================================

locals {
  schemas                     = ["RAW", "BRONZE", "SILVER", "GOLD"]
  snowflake_storage_role_name = "snowflake-geodallion-storage-integration"
  snowflake_storage_role_arn  = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/${local.snowflake_storage_role_name}"
}

# ============================================================================
# Account-level Snowflake objects
# ============================================================================

resource "snowflake_warehouse" "geodallion_xs" {
  name                = "GEODALLION_XS"
  warehouse_size      = "XSMALL"
  warehouse_type      = "STANDARD"
  auto_suspend        = 60
  auto_resume         = "true"
  initially_suspended = true
  comment             = "Geodallion default warehouse — Bronze/Silver/Gold queries"
}

# No account-match precondition (asymmetric to aws_s3_bucket.raw in main.tf):
# the Snowflake provider authenticates against var.snowflake_account_name
# itself — a wrong account fails auth before any DDL runs. The AWS precondition
# guards against env-var-vs-tfvars mismatch, a failure mode that Snowflake's
# auth model rules out.

resource "snowflake_database" "geodallion" {
  name    = "GEODALLION"
  comment = "Geodallion capstone — datacenter siting scoring data"

  lifecycle {
    prevent_destroy = true
  }
}

resource "snowflake_schema" "schemas" {
  for_each = toset(local.schemas)
  database = snowflake_database.geodallion.name
  name     = each.value
  comment  = "Geodallion ${each.value} layer"
}

resource "snowflake_account_role" "geodallion_dev" {
  name    = "GEODALLION_DEV"
  comment = "Geodallion ETL + analyst — read+write on RAW / BRONZE / SILVER / GOLD"
}

resource "snowflake_grant_account_role" "geodallion_dev_to_user" {
  role_name = snowflake_account_role.geodallion_dev.name
  user_name = var.snowflake_user
}

# ============================================================================
# Grants — warehouse, database, per-schema (USAGE + CREATE + DML + future)
# ============================================================================

resource "snowflake_grant_privileges_to_account_role" "wh_usage" {
  privileges        = ["USAGE"]
  account_role_name = snowflake_account_role.geodallion_dev.name
  on_account_object {
    object_type = "WAREHOUSE"
    object_name = snowflake_warehouse.geodallion_xs.name
  }
}

resource "snowflake_grant_privileges_to_account_role" "db_usage" {
  privileges        = ["USAGE"]
  account_role_name = snowflake_account_role.geodallion_dev.name
  on_account_object {
    object_type = "DATABASE"
    object_name = snowflake_database.geodallion.name
  }
}

resource "snowflake_grant_privileges_to_account_role" "schema_usage" {
  for_each          = snowflake_schema.schemas
  privileges        = ["USAGE"]
  account_role_name = snowflake_account_role.geodallion_dev.name
  on_schema {
    schema_name = "\"${snowflake_database.geodallion.name}\".\"${each.value.name}\""
  }
}

resource "snowflake_grant_privileges_to_account_role" "schema_create" {
  for_each          = snowflake_schema.schemas
  privileges        = ["CREATE TABLE", "CREATE VIEW", "CREATE STAGE", "CREATE FILE FORMAT"]
  account_role_name = snowflake_account_role.geodallion_dev.name
  on_schema {
    schema_name = "\"${snowflake_database.geodallion.name}\".\"${each.value.name}\""
  }
}

resource "snowflake_grant_privileges_to_account_role" "tables_all_dml" {
  for_each          = snowflake_schema.schemas
  privileges        = ["SELECT", "INSERT", "UPDATE", "DELETE", "TRUNCATE"]
  account_role_name = snowflake_account_role.geodallion_dev.name
  on_schema_object {
    all {
      object_type_plural = "TABLES"
      in_schema          = "\"${snowflake_database.geodallion.name}\".\"${each.value.name}\""
    }
  }
}

resource "snowflake_grant_privileges_to_account_role" "tables_future_dml" {
  for_each          = snowflake_schema.schemas
  privileges        = ["SELECT", "INSERT", "UPDATE", "DELETE", "TRUNCATE"]
  account_role_name = snowflake_account_role.geodallion_dev.name
  on_schema_object {
    future {
      object_type_plural = "TABLES"
      in_schema          = "\"${snowflake_database.geodallion.name}\".\"${each.value.name}\""
    }
  }
}

resource "snowflake_grant_privileges_to_account_role" "views_all_select" {
  for_each          = snowflake_schema.schemas
  privileges        = ["SELECT"]
  account_role_name = snowflake_account_role.geodallion_dev.name
  on_schema_object {
    all {
      object_type_plural = "VIEWS"
      in_schema          = "\"${snowflake_database.geodallion.name}\".\"${each.value.name}\""
    }
  }
}

resource "snowflake_grant_privileges_to_account_role" "views_future_select" {
  for_each          = snowflake_schema.schemas
  privileges        = ["SELECT"]
  account_role_name = snowflake_account_role.geodallion_dev.name
  on_schema_object {
    future {
      object_type_plural = "VIEWS"
      in_schema          = "\"${snowflake_database.geodallion.name}\".\"${each.value.name}\""
    }
  }
}

# ============================================================================
# Storage integration (Snowflake → S3)
# ============================================================================
#
# storage_aws_role_arn is the AWS role Snowflake will assume. Constructed from
# a local (account_id + hardcoded role name) so the integration does NOT
# depend on aws_iam_role.snowflake_storage — that would be a cycle, since the
# trust policy on aws_iam_role reads back from this resource's outputs.
#
# Result: TF creates this first, then aws_iam_role with the resolved trust
# values. Single apply, no manual ARN copy-paste between AWS and Snowflake.

resource "snowflake_storage_integration_aws" "raw" {
  name                 = "S3_GEODALLION_RAW"
  enabled              = true
  storage_provider     = "S3"
  storage_aws_role_arn = local.snowflake_storage_role_arn
  storage_allowed_locations = [
    "s3://${aws_s3_bucket.raw.id}/raw/",
    "s3://${aws_s3_bucket.raw.id}/bronze/",
  ]
  comment = "Snowflake → S3 read access for Geodallion raw + bronze prefixes"
}

resource "snowflake_grant_privileges_to_account_role" "integration_usage" {
  privileges        = ["USAGE"]
  account_role_name = snowflake_account_role.geodallion_dev.name
  on_account_object {
    object_type = "INTEGRATION"
    object_name = snowflake_storage_integration_aws.raw.name
  }
}

# ============================================================================
# AWS IAM role for Snowflake — trust wired via storage integration outputs
# ============================================================================

resource "aws_iam_role" "snowflake_storage" {
  name = local.snowflake_storage_role_name

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          AWS = snowflake_storage_integration_aws.raw.describe_output[0].iam_user_arn
        }
        Action = "sts:AssumeRole"
        Condition = {
          StringEquals = {
            "sts:ExternalId" = snowflake_storage_integration_aws.raw.describe_output[0].external_id
          }
        }
      }
    ]
  })

  tags = {
    Project     = "geodallion"
    Environment = "dev"
    ManagedBy   = "terraform"
  }
}

resource "aws_iam_role_policy" "snowflake_storage_inline" {
  name = "geodallion-dev-snowflake-storage-inline"
  role = aws_iam_role.snowflake_storage.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "ReadRawAndBronze"
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:GetObjectVersion",
        ]
        Resource = [
          "${aws_s3_bucket.raw.arn}/raw/*",
          "${aws_s3_bucket.raw.arn}/bronze/*",
        ]
      },
      {
        # Snowflake's storage-integration handshake calls s3:GetBucketLocation
        # on the bucket ARN before any LIST/COPY (region-discovery). Without
        # this, stage access fails AccessDenied before object reads — even if
        # ListBucket + GetObject below would otherwise succeed. The call has
        # no prefix scope, so it lives in its own statement outside the
        # ListRawBucketScoped prefix condition.
        Sid      = "GetBucketLocation"
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation"]
        Resource = [aws_s3_bucket.raw.arn]
      },
      {
        Sid      = "ListRawBucketScoped"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = [aws_s3_bucket.raw.arn]
        Condition = {
          StringLike = {
            "s3:prefix" = ["raw/*", "bronze/*"]
          }
        }
      }
    ]
  })
}
