output "api_url" {
  description = "The gateway's public origin: the web build's VITE_API_BASE_URL and the function's PUBLIC_BASE_URL."
  value       = local.api_url
}

output "web_url" {
  description = "The web app's public origin."
  value       = local.web_url
}

output "storybook_url" {
  description = "The Storybook's public origin."
  value       = local.storybook_url
}

output "web_cloudfront_url" {
  description = "The web app on its distribution's cloudfront.net name (same release; allowed by CORS too)."
  value       = "https://${aws_cloudfront_distribution.web.domain_name}"
}

output "web_bucket" {
  description = "The bucket the deploy job uploads web/build/client to."
  value       = aws_s3_bucket.site["web"].id
}

output "storybook_bucket" {
  description = "The bucket the deploy job uploads web/storybook-static to."
  value       = aws_s3_bucket.site["storybook"].id
}

output "web_distribution_id" {
  description = "The web app's distribution, invalidated after an upload."
  value       = aws_cloudfront_distribution.web.id
}

output "storybook_distribution_id" {
  description = "The Storybook's distribution, invalidated after an upload."
  value       = aws_cloudfront_distribution.storybook.id
}

output "function_name" {
  description = "The Lambda function running the gateway and the data server."
  value       = aws_lambda_function.api.function_name
}

output "ecr_repository_url" {
  description = "Where the deploy job pushes the image."
  value       = aws_ecr_repository.api.repository_url
}

output "custom_domain_dns_records" {
  description = "The CNAME each domain needs, to compare with the zone."
  value       = { for k, d in local.distributions : d.domain => d.target }
}
