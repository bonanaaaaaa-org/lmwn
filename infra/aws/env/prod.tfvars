# prod on AWS. Until the cut-over the AWS stack serves on its own -aws
# subdomains, beside infra/ on Google Cloud (which keeps the real names). To
# move the real names here, take them out of infra/env/prod.tfvars first, then
# set them here (infra/aws/README.md, Cut-over).
web_domain       = "hidden-gems-aws.bonanaaaaaa.dev"
api_domain       = "api-hidden-gems-aws.bonanaaaaaa.dev"
storybook_domain = "storybook-hidden-gems-aws.bonanaaaaaa.dev"
dns_zone         = "bonanaaaaaa.dev"
