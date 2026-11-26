# ---------------------------------------------------------------------------
# State backend — create bucket and lock table manually before first apply.
#
#   aws s3 mb s3://s3-tfstate-graspcore-prod-520569937554 --region eu-central-1
#   aws dynamodb create-table \
#     --table-name dynamodb-lock-graspcore-prod \
#     --attribute-definitions AttributeName=LockID,AttributeType=S \
#     --key-schema AttributeName=LockID,KeyType=HASH \
#     --billing-mode PAY_PER_REQUEST \
#     --region eu-central-1
#
#   (add --profile graspcore-prod to both commands, and enable bucket
#   versioning and point-in-time recovery for the lock table)
#
#   cd envs/prod && tofu init
# ---------------------------------------------------------------------------

terraform {
  backend "s3" {
    bucket         = "s3-tfstate-graspcore-prod-520569937554"
    key            = "graspcore/prod/terraform.tfstate"
    region         = "eu-central-1"
    encrypt        = true
    dynamodb_table = "dynamodb-lock-graspcore-prod"
    profile        = "graspcore-prod"
  }
}
