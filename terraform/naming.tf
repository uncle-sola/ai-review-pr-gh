module "naming" {
  source       = "git::https://github.com/uncle-sola/shared-tf.git//modules/naming?ref=5b11eab0300ab73551a27533ac9fc4a92b47937e" # v2.0.0
  environment  = var.environment
  project_code = "ALP"
  region       = var.location
}
