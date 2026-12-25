# TODO

- [ ] Create a read-only user for the docker registry (not very important for
  now). boniato's registry currently uses the S3 key from videotag's
  `s3_docker_registry.sh`, which can also write to the bucket. Create an IAM
  user with the read-only policy in `install/registry/README.md` ("The S3 key"),
  then run `./install/registry/install.sh <file with the new key>`.
