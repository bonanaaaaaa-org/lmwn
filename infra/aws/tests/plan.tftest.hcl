# Offline checks of what prod on AWS plans (mock providers, no cloud access):
#   terraform -chdir=infra/aws init -backend=false && terraform -chdir=infra/aws test

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }
  mock_resource "aws_apigatewayv2_api" {
    defaults = {
      api_endpoint  = "https://a1b2c3d4e5.execute-api.ap-southeast-7.amazonaws.com"
      execution_arn = "arn:aws:execute-api:ap-southeast-7:123456789012:a1b2c3d4e5"
    }
  }
  mock_resource "aws_lambda_function" {
    defaults = {
      invoke_arn = "arn:aws:apigateway:ap-southeast-7:lambda:path/2015-03-31/functions/arn:aws:lambda:ap-southeast-7:123456789012:function:lmwn-api/invocations"
    }
  }
  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      domain_name = "d111111abcdef8.cloudfront.net"
      arn         = "arn:aws:cloudfront::123456789012:distribution/EDFDVBD6EXAMPLE"
    }
  }
  mock_resource "aws_cloudfront_function" {
    defaults = {
      arn = "arn:aws:cloudfront::123456789012:function/lmwn-spa-rewrite"
    }
  }
  mock_resource "aws_s3_bucket" {
    defaults = {
      arn = "arn:aws:s3:::mock-bucket"
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:ap-southeast-1:123456789012:log-group:/aws/lambda/lmwn-api"
    }
  }
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/lmwn-api"
    }
  }
}

mock_provider "aws" {
  alias = "us_east_1"

  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
      domain_validation_options = [
        {
          domain_name           = "hidden-gems-aws.bonanaaaaaa.dev"
          resource_record_name  = "_a.hidden-gems-aws.bonanaaaaaa.dev."
          resource_record_type  = "CNAME"
          resource_record_value = "_a.acm-validations.aws."
        },
        {
          domain_name           = "api-hidden-gems-aws.bonanaaaaaa.dev"
          resource_record_name  = "_b.api-hidden-gems-aws.bonanaaaaaa.dev."
          resource_record_type  = "CNAME"
          resource_record_value = "_b.acm-validations.aws."
        },
        {
          domain_name           = "storybook-hidden-gems-aws.bonanaaaaaa.dev"
          resource_record_name  = "_c.storybook-hidden-gems-aws.bonanaaaaaa.dev."
          resource_record_type  = "CNAME"
          resource_record_value = "_c.acm-validations.aws."
        },
      ]
    }
  }
  mock_resource "aws_acm_certificate_validation" {
    defaults = {
      certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
    }
  }
}

mock_provider "cloudflare" {
  mock_data "cloudflare_zone" {
    defaults = {
      zone_id = "0123456789abcdef0123456789abcdef"
    }
  }
}

variables {
  region           = "ap-southeast-1"
  api_image        = "123456789012.dkr.ecr.ap-southeast-1.amazonaws.com/lmwn/api:0123abc"
  web_domain       = "hidden-gems-aws.bonanaaaaaa.dev"
  api_domain       = "api-hidden-gems-aws.bonanaaaaaa.dev"
  storybook_domain = "storybook-hidden-gems-aws.bonanaaaaaa.dev"
  dns_zone         = "bonanaaaaaa.dev"
}

run "prod_runs_the_gateway_and_data_server_in_one_function" {
  command = apply

  assert {
    condition     = aws_lambda_function.api.package_type == "Image" && aws_lambda_function.api.image_uri == var.api_image
    error_message = "the function runs the image the deploy job pushed."
  }
  assert {
    condition     = aws_lambda_function.api.architectures == tolist(["x86_64"])
    error_message = "x86_64: the data server's mongod has no arm64 build."
  }
  assert {
    condition = (
      aws_lambda_function.api.environment[0].variables.GUIDE_SERVICE_URL == "http://localhost:8888" &&
      aws_lambda_function.api.environment[0].variables.RESTAURANT_SERVICE_URL == "http://localhost:9999" &&
      aws_lambda_function.api.environment[0].variables.PHOTO_SERVICE_URL == "http://localhost:7777"
    )
    error_message = "the gateway reaches the data server on localhost, in the same container."
  }
  assert {
    condition     = aws_lambda_function.api.environment[0].variables.PUBLIC_BASE_URL == "https://api-hidden-gems-aws.bonanaaaaaa.dev"
    error_message = "photo URLs point at the API domain."
  }
  assert {
    condition = jsondecode(aws_lambda_function.api.environment[0].variables.CORS_ALLOWED_ORIGINS) == [
      "https://hidden-gems-aws.bonanaaaaaa.dev",
      "https://d111111abcdef8.cloudfront.net",
    ]
    error_message = "CORS allows the web app's domain and its cloudfront.net name, nothing else."
  }
  assert {
    condition = (
      aws_iam_role.api.path == "/app/" &&
      aws_iam_role.api.permissions_boundary == "arn:aws:iam::123456789012:policy/GitHubDeployBoundary"
    )
    error_message = "the function's role is under /app/ with the account's boundary, as the deploy role requires."
  }
  assert {
    condition     = aws_lambda_function.api.memory_size >= 1024 && aws_lambda_function.api.timeout == 30
    error_message = "at least 1 GB for mongod and sharp, and Cloud Run's 30 s timeout."
  }
}

run "cloudfront_reaches_the_function_through_the_http_api" {
  command = apply

  assert {
    condition     = one(aws_cloudfront_distribution.api.origin).domain_name == "a1b2c3d4e5.execute-api.ap-southeast-7.amazonaws.com"
    error_message = "the API distribution's origin is the HTTP API's host."
  }
  assert {
    condition = (
      aws_apigatewayv2_integration.api.integration_type == "AWS_PROXY" &&
      aws_apigatewayv2_integration.api.payload_format_version == "2.0" &&
      aws_apigatewayv2_integration.api.integration_uri == aws_lambda_function.api.invoke_arn &&
      aws_apigatewayv2_route.api.route_key == "$default"
    )
    error_message = "every request goes to the function as a version 2.0 proxy event, which the Web Adapter reads."
  }
  assert {
    condition = (
      aws_lambda_permission.api_gateway.principal == "apigateway.amazonaws.com" &&
      aws_lambda_permission.api_gateway.source_arn == "arn:aws:execute-api:ap-southeast-7:123456789012:a1b2c3d4e5/*/*"
    )
    error_message = "only this HTTP API may invoke the function."
  }
  assert {
    condition = (
      aws_apigatewayv2_stage.api.default_route_settings[0].throttling_rate_limit > 0 &&
      aws_apigatewayv2_stage.api.default_route_settings[0].throttling_burst_limit > 0
    )
    error_message = "the HTTP API is public, so its stage must be throttled."
  }
  assert {
    condition     = contains(aws_cloudfront_cache_policy.api.parameters_in_cache_key_and_forwarded_to_origin[0].headers_config[0].headers[0].items, "Origin")
    error_message = "cached API answers are keyed by Origin, so one origin's CORS answer never reaches another."
  }
  assert {
    condition     = aws_cloudfront_cache_policy.api.default_ttl == 0
    error_message = "the API is cached only as long as the gateway's Cache-Control says."
  }
}

run "the_sites_are_private_buckets_behind_cloudfront" {
  command = apply

  assert {
    condition = alltrue([for b in aws_s3_bucket_public_access_block.site : (
      b.block_public_acls && b.block_public_policy && b.ignore_public_acls && b.restrict_public_buckets
    )])
    error_message = "the site buckets are never public."
  }
  assert {
    condition = alltrue([for k, p in aws_s3_bucket_policy.site :
      jsondecode(p.policy).Statement[0].Condition.StringEquals["AWS:SourceArn"] == local.distribution_arns[k]
    ])
    error_message = "each bucket is read only by its own distribution."
  }
  assert {
    condition     = contains(jsondecode(aws_s3_bucket_policy.site["web"].policy).Statement[0].Action, "s3:ListBucket")
    error_message = "ListBucket, so a missing file is 404 rather than 403."
  }
  assert {
    condition     = one(aws_cloudfront_distribution.web.default_cache_behavior[0].function_association).event_type == "viewer-request"
    error_message = "the web app's routes are rewritten to the SPA."
  }
  assert {
    condition     = length(aws_cloudfront_distribution.storybook.default_cache_behavior[0].function_association) == 0
    error_message = "the Storybook has no rewrite: a missing file is 404."
  }
  assert {
    condition = anytrue([for i in aws_cloudfront_response_headers_policy.storybook.custom_headers_config[0].items :
      i.header == "X-Robots-Tag" && i.value == "noindex, nofollow"
    ])
    error_message = "the Storybook is kept out of search results."
  }
  assert {
    condition = alltrue([for d in [aws_cloudfront_distribution.web, aws_cloudfront_distribution.storybook, aws_cloudfront_distribution.api] :
      d.default_cache_behavior[0].viewer_protocol_policy == "redirect-to-https"
    ])
    error_message = "every distribution redirects HTTP to HTTPS."
  }
}

run "the_domains_point_at_cloudfront_with_a_validated_certificate" {
  command = apply

  assert {
    condition = (
      aws_cloudfront_distribution.web.aliases == toset([var.web_domain]) &&
      aws_cloudfront_distribution.api.aliases == toset([var.api_domain]) &&
      aws_cloudfront_distribution.storybook.aliases == toset([var.storybook_domain])
    )
    error_message = "each distribution serves its own domain."
  }
  assert {
    condition = (
      aws_acm_certificate.sites.domain_name == var.web_domain &&
      toset(aws_acm_certificate.sites.subject_alternative_names) == toset([var.api_domain, var.storybook_domain])
    )
    error_message = "one certificate covers the three domains."
  }
  assert {
    condition = (
      length(cloudflare_dns_record.certificate_validation) == 3 &&
      cloudflare_dns_record.certificate_validation["hidden-gems-aws.bonanaaaaaa.dev"].name == "_a.hidden-gems-aws.bonanaaaaaa.dev" &&
      cloudflare_dns_record.certificate_validation["hidden-gems-aws.bonanaaaaaa.dev"].content == "_a.acm-validations.aws"
    )
    error_message = "each domain has its ACM validation record in the zone, without the trailing dot."
  }
  assert {
    condition     = alltrue([for r in cloudflare_dns_record.domains : r.type == "CNAME" && !r.proxied && r.content == "d111111abcdef8.cloudfront.net"])
    error_message = "each domain is a DNS-only CNAME to its distribution."
  }
  assert {
    condition     = toset([for r in cloudflare_dns_record.domains : r.name]) == toset([var.web_domain, var.api_domain, var.storybook_domain])
    error_message = "the three domains get records."
  }
}

run "regional_resources_follow_the_region_variable" {
  # A new AWS_REGION must replace these, not leave them where state says.
  variables {
    region    = "ap-southeast-7"
    api_image = "123456789012.dkr.ecr.ap-southeast-7.amazonaws.com/lmwn/api:0123abc"
  }

  assert {
    condition = alltrue(concat(
      [for r in [aws_ecr_repository.api, aws_ecr_lifecycle_policy.api, aws_cloudwatch_log_group.api, aws_lambda_function.api, aws_apigatewayv2_api.api, aws_apigatewayv2_integration.api, aws_apigatewayv2_route.api, aws_apigatewayv2_stage.api, aws_lambda_permission.api_gateway] : r.region == "ap-southeast-7"],
      [for r in concat(values(aws_s3_bucket.site), values(aws_s3_bucket_public_access_block.site), values(aws_s3_bucket_ownership_controls.site), values(aws_s3_bucket_server_side_encryption_configuration.site), values(aws_s3_bucket_policy.site)) : r.region == "ap-southeast-7"],
    ))
    error_message = "Every regional resource must set region = var.region."
  }

  assert {
    condition     = aws_ecr_repository.api.force_delete
    error_message = "The repository must be deletable with its images, or a region change fails."
  }
}

run "dns_record_comments_fit_cloudflare" {
  command = apply

  # The prod domains: the Storybook's ACM record once named its domain and
  # came to 104 characters.
  assert {
    condition = alltrue([for r in concat(values(cloudflare_dns_record.certificate_validation), values(cloudflare_dns_record.domains)) :
      length(r.comment) <= 100
    ])
    error_message = "Cloudflare refuses a DNS record comment over 100 characters."
  }
}

run "domains_must_be_in_the_zone" {
  command = plan

  variables {
    web_domain = "hidden-gems.example.com"
  }

  expect_failures = [var.dns_zone]
}

run "api_image_must_be_in_ecr" {
  command = plan

  variables {
    api_image = "ghcr.io/example/api:latest"
  }

  expect_failures = [var.api_image]
}
