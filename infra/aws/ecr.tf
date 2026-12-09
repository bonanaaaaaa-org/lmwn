# The image registry. The deploy job creates it first (scripts/ensure-registry.sh)
# and pushes the commit's image before the full apply, since the function needs
# the image to exist.
resource "aws_ecr_repository" "api" {
  name = "${local.name}/api"
  # A tag is a commit: it never moves, so a re-run plans no change.
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false

  image_scanning_configuration {
    scan_on_push = true
  }
}

# Keeps the 5 newest images; Lambda needs only the one it runs, the rest are
# for rolling back.
resource "aws_ecr_lifecycle_policy" "api" {
  repository = aws_ecr_repository.api.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the 5 newest images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 5
      }
      action = { type = "expire" }
    }]
  })
}
