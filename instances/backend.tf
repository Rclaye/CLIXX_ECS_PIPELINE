terraform{
    backend "s3"{
        bucket= "ecs-docker-bucket"
        key = "terraform.tfstate"
        region="us-east-1"
        }
}