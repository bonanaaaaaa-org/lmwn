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

# CloudFront reaches the function through an API Gateway HTTP API: Lambda
# function URLs don't exist in every region (not in ap-southeast-7). An HTTP
# API can't require CloudFront's signature as a function URL could, so its
# execute-api address is public too; the data is public, and the stage's
# throttle caps what a caller bypassing CloudFront's cache can cost.
resource "aws_apigatewayv2_api" "api" {
  region = var.region

  name          = "${local.name}-api"
  protocol_type = "HTTP"
  description   = "Proxies every request to the ${local.name}-api function; CloudFront is its front door"
}

resource "aws_apigatewayv2_integration" "api" {
  region = var.region

  api_id                 = aws_apigatewayv2_api.api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.api.invoke_arn
  payload_format_version = "2.0"
  # API Gateway's ceiling, and the function's timeout.
  timeout_milliseconds = 30000
}

resource "aws_apigatewayv2_route" "api" {
  region = var.region

  api_id    = aws_apigatewayv2_api.api.id
  route_key = "$default"
  target    = "integrations/${aws_apigatewayv2_integration.api.id}"
}

resource "aws_apigatewayv2_stage" "api" {
  region = var.region

  api_id      = aws_apigatewayv2_api.api.id
  name        = "$default"
  auto_deploy = true

  default_route_settings {
    throttling_rate_limit  = var.api_throttle_rate
    throttling_burst_limit = var.api_throttle_burst
  }
}

resource "aws_lambda_permission" "api_gateway" {
  region = var.region

  statement_id  = "AllowApiGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.api.execution_arn}/*/*"
}
