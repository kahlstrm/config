#!/bin/sh
# Creates the buckets, their policies and the users scoped to them, through rustfs's S3 and admin
# APIs signed with the root credential. Each call creates or replaces, so a rerun undoes drift.
# Each user's keys are in /users/<user>/access-key and secret-key.
set -eu

# rustfs serves TLS under this name; the Job's hostAliases pin it to rustfs's ClusterIP.
endpoint=https://s3.kube.kalski.xyz:9000
admin="$(cat /admin/access-key):$(cat /admin/secret-key)"

call() {
  curl --silent --show-error --fail-with-body --aws-sigv4 aws:amz:us-east-1:s3 --user "$admin" "$@"
  echo
}

# Reads the policy document from stdin.
policy() {
  call --request PUT "$endpoint/rustfs/admin/v3/add-canned-policy?name=$1" --data-binary @-
}

# user <user> <policy>
user() {
  access_key=$(cat "/users/$1/access-key")
  secret_key=$(cat "/users/$1/secret-key")
  call --request PUT "$endpoint/rustfs/admin/v3/add-user?accessKey=$access_key" \
    --header 'Content-Type: application/json' --data-binary @- <<EOF
{"secretKey": "$secret_key", "status": "enabled"}
EOF
  call --request PUT \
    "$endpoint/rustfs/admin/v3/set-user-or-group-policy?policyName=$2&userOrGroup=$access_key&isGroup=false"
  echo "user $access_key has policy $2"
}

# remove_user <user> <policy>: deletes a user this script no longer creates, then its policy, while
# they exist, so a rerun does nothing. Propagates curl failures and rejects unexpected HTTP codes.
remove_user() {
  access_key=$(cat "/users/$1/access-key")
  code=$(status "$endpoint/rustfs/admin/v3/user-info?accessKey=$access_key")
  case "$code" in
    200)
      call --request DELETE "$endpoint/rustfs/admin/v3/remove-user?accessKey=$access_key"
      echo "removed user $access_key"
      ;;
    404) ;;
    *)
      echo "unexpected status $code checking user $access_key" >&2
      exit 1
      ;;
  esac
  code=$(status "$endpoint/rustfs/admin/v3/info-canned-policy?name=$2")
  case "$code" in
    200)
      call --request DELETE "$endpoint/rustfs/admin/v3/remove-canned-policy?name=$2"
      echo "removed policy $2"
      ;;
    404) ;;
    *)
      echo "unexpected status $code checking policy $2" >&2
      exit 1
      ;;
  esac
}

# The HTTP status of a signed GET. Fails non-zero on transport errors.
status() {
  curl --silent --show-error --output /dev/null --write-out '%{http_code}' --aws-sigv4 aws:amz:us-east-1:s3 --user "$admin" "$1"
}

# rustfs may still be starting.
tries=0
until curl --silent --fail --output /dev/null "$endpoint/health/ready"; do
  tries=$((tries + 1))
  [ "$tries" -lt 60 ] || { echo "rustfs is not ready" >&2; exit 1; }
  sleep 5
done

# The proof of concept's thread data, and the self-hosted deployment's. Its user can use only
# this bucket.
call --request PUT "$endpoint/katalyst-poc"
policy katalyst-poc <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["s3:*"],
      "Resource": ["arn:aws:s3:::katalyst-poc", "arn:aws:s3:::katalyst-poc/*"]
    }
  ]
}
EOF
user katalyst-poc katalyst-poc

# The self-hosted deployment's control plane: its workerd cluster's Durable Objects and leases under
# control-plane/. It is kept apart from the thread data, so the thread-data key cannot write it.
call --request PUT "$endpoint/katalyst-fleet"
policy katalyst-fleet-node <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["s3:*"],
      "Resource": ["arn:aws:s3:::katalyst-fleet", "arn:aws:s3:::katalyst-fleet/*"]
    }
  ]
}
EOF
user katalyst-fleet-node katalyst-fleet-node
# celld's deploy Job, which used this user, is retired. Once this has run on the cluster, drop this
# line, the Secret katalyst-fleet-deploy, and its projection in setup.yaml.
remove_user katalyst-fleet-deploy katalyst-fleet-deploy

# The control plane's storage issuer, which creates one user per thread and signs their
# sessions. katalyst-issuer-policy.json mirrors control-plane/src/core/storage/rustfs-policies/
# admin.json in KatalystSoftware/katalyst; keep the two in sync.
policy katalyst-issuer </setup/katalyst-issuer-policy.json
user katalyst-issuer katalyst-issuer
