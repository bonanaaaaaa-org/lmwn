# The web app (web/build/client) and the Storybook (web/storybook-static) as
# static files in private S3 buckets, which only their CloudFront distribution
# reads (cloudfront.tf). Terraform makes the buckets; the deploy job uploads the
# files with their Cache-Control (scripts/deploy-static.sh).

locals {
  sites = {
    web       = "${local.name}-web-${data.aws_caller_identity.this.account_id}-${var.region}"
    storybook = "${local.name}-storybook-${data.aws_caller_identity.this.account_id}-${var.region}"
  }
  distribution_arns = {
    web       = aws_cloudfront_distribution.web.arn
    storybook = aws_cloudfront_distribution.storybook.arn
  }
}

resource "aws_s3_bucket" "site" {
  for_each = local.sites
  region   = var.region

  bucket = each.value
  # Every file is rebuilt and uploaded by each deploy.
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "site" {
  for_each = aws_s3_bucket.site
  region   = var.region

  bucket                  = each.value.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "site" {
  for_each = aws_s3_bucket.site
  region   = var.region

  bucket = each.value.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "site" {
  for_each = aws_s3_bucket.site
  region   = var.region

  bucket = each.value.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Only the site's own distribution reads it. ListBucket too, so a missing file
# answers 404 rather than 403 (a missing hashed asset must be a 404).
resource "aws_s3_bucket_policy" "site" {
  for_each = aws_s3_bucket.site
  region   = var.region

  bucket = each.value.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "CloudFrontReadOnly"
      Effect    = "Allow"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Action    = ["s3:GetObject", "s3:ListBucket"]
      Resource  = [each.value.arn, "${each.value.arn}/*"]
      Condition = {
        StringEquals = { "AWS:SourceArn" = local.distribution_arns[each.key] }
      }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.site]
}
