# One ACM certificate (us-east-1, as CloudFront requires) for the three
# domains, validated by DNS records in the Cloudflare zone, and a CNAME per
# domain to its distribution. All DNS only, not proxied: CloudFront terminates
# TLS with this certificate.
#
# The certificate is issued before any CNAME points at CloudFront, so moving a
# domain here serves HTTPS at once (.dev is HTTPS only). A name can't have a
# CNAME beside other records, so a domain still served by infra/ (A and TXT
# records) must be taken out of infra/env/prod.tfvars first (README, Cut-over).

data "cloudflare_zone" "this" {
  filter = {
    name = var.dns_zone
  }
}

resource "aws_acm_certificate" "sites" {
  provider = aws.us_east_1

  domain_name               = var.web_domain
  subject_alternative_names = [var.api_domain, var.storybook_domain]
  validation_method         = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

locals {
  # Keyed by domain, which is known at plan time; ACM's record names and values
  # are not.
  certificate_domains = toset([var.web_domain, var.api_domain, var.storybook_domain])
  validation_records = {
    for o in aws_acm_certificate.sites.domain_validation_options : o.domain_name => o
  }

  distributions = {
    web       = { domain = var.web_domain, target = aws_cloudfront_distribution.web.domain_name }
    api       = { domain = var.api_domain, target = aws_cloudfront_distribution.api.domain_name }
    storybook = { domain = var.storybook_domain, target = aws_cloudfront_distribution.storybook.domain_name }
  }
}

resource "cloudflare_dns_record" "certificate_validation" {
  for_each = local.certificate_domains

  zone_id = data.cloudflare_zone.this.zone_id
  name    = trimsuffix(local.validation_records[each.key].resource_record_name, ".")
  type    = local.validation_records[each.key].resource_record_type
  content = trimsuffix(local.validation_records[each.key].resource_record_value, ".")
  ttl     = 1
  proxied = false
  # Cloudflare caps a comment at 100 characters, so it names no domain.
  comment = "lmwn ACM validation (Terraform, bonanaaaaaa-org/lmwn infra/aws)"
}

resource "aws_acm_certificate_validation" "sites" {
  provider = aws.us_east_1

  certificate_arn         = aws_acm_certificate.sites.arn
  validation_record_fqdns = [for r in cloudflare_dns_record.certificate_validation : r.name]
}

resource "cloudflare_dns_record" "domains" {
  for_each = local.distributions

  zone_id = data.cloudflare_zone.this.zone_id
  name    = each.value.domain
  type    = "CNAME"
  content = each.value.target
  ttl     = 1
  proxied = false
  comment = "lmwn ${each.key} on CloudFront (Terraform, bonanaaaaaa-org/lmwn infra/aws)"
}
