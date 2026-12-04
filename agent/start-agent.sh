#!/usr/bin/env sh
set -eu

secret_file=/run/secrets/agent-secret
if [ ! -r "$secret_file" ]; then
    printf '%s\n' 'Agent connection secret is missing or unreadable.' >&2
    exit 1
fi

JENKINS_SECRET=$(cat "$secret_file")
if [ -z "$JENKINS_SECRET" ]; then
    printf '%s\n' 'Agent connection secret is empty.' >&2
    exit 1
fi
export JENKINS_SECRET

exec /usr/local/bin/jenkins-agent "$@"
