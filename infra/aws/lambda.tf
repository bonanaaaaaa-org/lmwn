# The gateway and the provided data server in one container image
# (api-gateway/lambda.Dockerfile): Lambda has no sidecars, so the image's
# entrypoint starts the data server, waits for its ports, then runs the gateway,
# and the Lambda Web Adapter extension turns each invocation into an HTTP
# request to it. Each execution environment seeds its own in-memory copy of the
# sample data, as each Cloud Run instance does. Scales to zero.

resource "aws_iam_role" "api" {
  name = "${local.name}-api"
  # The deploy role may create roles only under /app/ and only with the
  # account's boundary attached (repo-management's
  # bootstrap-workload-account.sh).
  path                 = "/app/"
  permissions_boundary = local.permissions_boundary_arn

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

# Logs only: neither program calls an AWS API.
resource "aws_iam_role_policy" "api_logs" {
  name = "logs"
  role = aws_iam_role.api.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = "${aws_cloudwatch_log_group.api.arn}:*"
    }]
  })
}

resource "aws_cloudwatch_log_group" "api" {
  region = var.region

  name              = "/aws/lambda/${local.name}-api"
  retention_in_days = var.log_retention_days
}

resource "aws_lambda_function" "api" {
  region = var.region

  function_name = "${local.name}-api"
  role          = aws_iam_role.api.arn
  package_type  = "Image"
  image_uri     = var.api_image
  # The data server's mongod is built for x86-64 only.
  architectures = ["x86_64"]
  memory_size   = var.lambda_memory_mb
  # As Cloud Run's request timeout. A cold start's seed runs inside the first
  # request (AWS_LWA_ASYNC_INIT), so this also bounds it.
  timeout = 30
  # mongod's data files go in /tmp; the sample data is small.
  ephemeral_storage {
    size = 512
  }
  reserved_concurrent_executions = var.lambda_reserved_concurrency

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.api.name
  }

  environment {
    variables = {
      # The data server's three ports, in the same container.
      GUIDE_SERVICE_URL      = "http://localhost:8888"
      RESTAURANT_SERVICE_URL = "http://localhost:9999"
      PHOTO_SERVICE_URL      = "http://localhost:7777"
      # Photo URLs from the data server point at localhost:7777; the gateway
      # rewrites them to its own /photos route on this origin.
      PUBLIC_BASE_URL = local.api_url
      # pydantic-settings reads a list setting as JSON.
      CORS_ALLOWED_ORIGINS = jsonencode(local.cors_allowed_origins)
    }
  }

  depends_on = [aws_iam_role_policy.api_logs]
}

# Reached only through CloudFront (cloudfront.tf): AWS_IAM auth, and only the
# API distribution may invoke it, signing requests with its origin access
# control.
resource "aws_lambda_function_url" "api" {
  region = var.region

  function_name      = aws_lambda_function.api.function_name
  authorization_type = "AWS_IAM"
  invoke_mode        = "BUFFERED"
}

resource "aws_lambda_permission" "cloudfront_url" {
  region = var.region

  statement_id           = "AllowCloudFrontInvokeFunctionUrl"
  action                 = "lambda:InvokeFunctionUrl"
  function_name          = aws_lambda_function.api.function_name
  principal              = "cloudfront.amazonaws.com"
  source_arn             = aws_cloudfront_distribution.api.arn
  function_url_auth_type = "AWS_IAM"
}

# Function URLs also need lambda:InvokeFunction for the same caller.
resource "aws_lambda_permission" "cloudfront_invoke" {
  region = var.region

  statement_id  = "AllowCloudFrontInvokeFunction"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api.function_name
  principal     = "cloudfront.amazonaws.com"
  source_arn    = aws_cloudfront_distribution.api.arn
}
