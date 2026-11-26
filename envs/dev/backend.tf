# ---------------------------------------------------------------------------
# State backend — create bucket and lock table manually before first apply.
#
#   aws s3 mb s3://s3-tfstate-graspcore-dev-214041897411 --region eu-central-1
#   aws dynamodb create-table \
#     --table-name dynamodb-lock-graspcore-dev \
#     --attribute-definitions AttributeName=LockID,AttributeType=S \
#     --key-schema AttributeName=LockID,KeyType=HASH \
#     --billing-mode PAY_PER_REQUEST \
#     --region eu-central-1
#
#   cd envs/dev && tofu init
# ---------------------------------------------------------------------------

terraform {
  backend "s3" {
    bucket         = "s3-tfstate-graspcore-dev-214041897411"
    key            = "graspcore/dev/terraform.tfstate"
    region         = "eu-central-1"
    encrypt        = true
    dynamodb_table = "dynamodb-lock-graspcore-dev"
    profile        = "graspcore-dev"
  }
}
