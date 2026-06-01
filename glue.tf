# Glue Python Shell job — stream Geofabrik PBF → S3 multipart (no local disk).
# Triggered ad-hoc via `aws glue start-job-run` with --arguments setting
# --SOURCE_URL and --S3_KEY. Script is TF-managed via aws_s3_object below
# (source_hash drives re-upload on local edits).

# IAM service role for Glue jobs.

resource "aws_iam_role" "glue_service" {
  name = "geodallion-dev-glue-service"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = "glue.amazonaws.com" }
        Action    = "sts:AssumeRole"
      }
    ]
  })

  tags = {
    Project     = "geodallion"
    Environment = "dev"
    ManagedBy   = "terraform"
  }
}

# Inline policy — fetch-only scope. Subsequent commits widen this to cover
# Bronze writes, tools/jars reads, etc. as the relevant Glue jobs land.

resource "aws_iam_role_policy" "glue_inline" {
  name = "geodallion-dev-glue-inline"
  role = aws_iam_role.glue_service.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadScripts"
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = ["${aws_s3_bucket.raw.arn}/scripts/*"]
      },
      {
        Sid      = "WriteRawGeofabrik"
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:AbortMultipartUpload"]
        Resource = ["${aws_s3_bucket.raw.arn}/raw/geofabrik/*"]
      },
      {
        Sid      = "ListRawBucket"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = [aws_s3_bucket.raw.arn]
      },
      {
        Sid    = "CloudWatchLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
        ]
        Resource = "arn:aws:logs:${var.aws_region}:${data.aws_caller_identity.current.account_id}:log-group:/aws-glue/*"
      },
      {
        Sid      = "PassRoleToGlue"
        Effect   = "Allow"
        Action   = ["iam:PassRole"]
        Resource = aws_iam_role.glue_service.arn
        Condition = {
          StringEquals = {
            "iam:PassedToService" = "glue.amazonaws.com"
          }
        }
      },
    ]
  })
}

# Glue Python Shell job for streaming Geofabrik PBF → S3 raw.

resource "aws_s3_object" "script_fetch_geofabrik" {
  bucket      = aws_s3_bucket.raw.bucket
  key         = "scripts/glue_pythonshell_fetch_geofabrik.py"
  source      = "${path.module}/backend/scripts/glue_pythonshell_fetch_geofabrik.py"
  source_hash = filemd5("${path.module}/backend/scripts/glue_pythonshell_fetch_geofabrik.py")

  tags = {
    Project     = "geodallion"
    Environment = "dev"
    ManagedBy   = "terraform"
  }
}

resource "aws_glue_job" "fetch_geofabrik" {
  name         = "geodallion-dev-fetch-geofabrik"
  role_arn     = aws_iam_role.glue_service.arn
  glue_version = "3.0"
  max_capacity = 0.0625
  timeout      = 120

  command {
    name            = "pythonshell"
    script_location = "s3://${aws_s3_object.script_fetch_geofabrik.bucket}/${aws_s3_object.script_fetch_geofabrik.key}"
    python_version  = "3.9"
  }

  tags = {
    Project     = "geodallion"
    Environment = "dev"
    ManagedBy   = "terraform"
  }
}
