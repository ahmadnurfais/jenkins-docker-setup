# Jenkins controller and agent

Shared Docker Compose setup for a Jenkins controller and Linux build agent.
Install the same setup files on each host and run the required role.
Host-specific settings belong in `.env`; connection secrets stay on their agent host.

## Configuration files

`.env` is the active host configuration loaded by Docker Compose.
`.env.example` is the shared template for both roles. Copy it once to `.env`, then
fill the settings required by the host's role. A host running both roles uses the same
`.env`. Preserve existing values and add new template keys during setup updates.

Keep `.env` and `secrets/` private to the host. Share `.env.example` and Compose files.

| Role | Compose file | Resources | Persistent storage |
| --- | --- | --- | --- |
| Controller | `compose.yaml` | 2 CPUs, 2 GiB RAM, 1 GiB maximum Java heap | Named volume or configured host directory |
| Agent | `compose.agent.yaml` | 6 CPUs, 8 GiB RAM | Host workspace at the same path inside the container |

The controller uses Jenkins 2.580.2 and Java 21, with zero build executors.
The agent includes .NET SDK 10.0.400, Node 24.20.0, pnpm 11.24.0, Python 3,
Git, and the Docker CLI. `controller/plugins.txt` pins the controller plugins and
their dependencies. The image build uses these versions without selecting latest dependencies.

## Controller host

1. Prepare controller settings:

   ```bash
   cp .env.example .env
   ```

   Set `JENKINS_HOME_SOURCE` to an absolute host directory. Create it before startup
   with ownership `1000:1000` and mode `0700`. Without this setting, Compose uses
   its `controller-home` named volume. Existing installations must preserve their
   storage selection or migrate the data before switching it. Agent settings can
   remain empty on a controller-only host.

2. Validate, build, and start a fresh controller:

   ```bash
   docker compose config --quiet
   docker compose build controller
   docker compose up -d --wait --wait-timeout 300 controller
   ```

   Validation must pass and startup must report a healthy controller.
   For migration, restore data and load the existing image first, then start with
   `--no-build` as described below.

3. Configure the reverse proxy to reach `127.0.0.1:9080`. Terminate HTTPS there and
   forward the original host, client address, and protocol. Forward WebSocket
   upgrade headers for inbound agents and disable request buffering for HTTP CLI
   traffic. Port `50000` does not need publication for WebSocket agents.

4. Complete the fresh-install setup wizard using the initial password:

   ```bash
   docker compose exec controller cat /var/jenkins_home/secrets/initialAdminPassword
   ```

   The image includes plugins. Set the Jenkins instance address to the externally
   reachable controller address. Keep controller executors at zero.

5. Create a permanent inbound node with one executor and the label required by its
   jobs. Match its name to `JENKINS_AGENT_NAME` and remote root to
   `JENKINS_AGENT_WORKDIR`. Use WebSocket transport. Store its connection secret
   on the agent host.

The controller does not require agent secrets, the Docker socket, or external-service networks.
Its restart policy is `on-failure:5`; it does not guarantee startup after a host reboot.

## Agent host

1. Prepare agent settings:

   ```bash
   cp .env.example .env
   stat -c '%g' /var/run/docker.sock
   ```

   Fill `JENKINS_URL` with the controller address and `DOCKER_SOCKET_GID` with the
   reported socket group ID. Both are required; the controller address has no fallback.
   Set `JENKINS_AGENT_NAME` and `JENKINS_AGENT_WORKDIR` to match the controller node.
   Preserve existing `.env` settings when configuring an existing installation.
   `JENKINS_HOME_SOURCE` can remain empty on an agent-only host.

2. Create the configured workspace directory on the host with ownership compatible
   with UID `1000`. Compose mounts it at the same path inside the agent so build
   containers launched through the host Docker engine can access its files.

3. Save the node connection secret in `secrets/agent-secret`. Use directory mode
   `0700`, file mode `0600`, and ownership readable by UID `1000`. Do not include
   secrets in images or shared setup archives.

4. Validate, build, and start the agent:

   ```bash
   docker compose -f compose.agent.yaml config --quiet
   docker compose -f compose.agent.yaml build agent
   docker compose -f compose.agent.yaml up -d agent
   docker compose -f compose.agent.yaml logs --tail 50 agent
   ```

   Logs must report `WebSocket connection open` and `Connected`. Confirm the node
   appears online in Jenkins. The agent does not start a controller.

The agent runs without root privileges but mounts the host Docker socket.
Jobs with Docker access can control that host and require trusted code.
Its restart policy is `no`; start it after a host or Docker restart.

### Customize agent tools

The SDKs and packages in `agent/Dockerfile` serve the selected build workloads;
Jenkins does not require .NET, Node, or pnpm. Add tools needed by jobs that execute
inside the agent. For projects requiring different toolchains, jobs can launch separate
SDK containers instead. Those containers require their own environment, workspace
mounts, network access, and resource limits.

Make persistent tool changes in `agent/Dockerfile`. Interactive package installations
inside a running agent disappear when the container is recreated.

For an operating-system package, add it to the existing `apt-get install` list.
For example, add `make` alongside `git`:

```dockerfile
        git \
        make \
        openssh-client \
```

For an additional SDK, use a fixed version and verify its download against the
publisher's checksum. The existing .NET installation demonstrates this pattern:
download the versioned archive, verify SHA-512, extract into `/opt/dotnet`, and remove
the archive. Another .NET SDK version can use the same installation directory.
Replace both the archive address and checksum when changing versions; keep
`DOTNET_ROOT` and `PATH` consistent with the installation directory.

For an SDK supplied by a compatible container image, a multi-stage copy is another
option. This example adds Go; replace the version and digest placeholders with a
chosen release and its verified image digest before building:

```dockerfile
FROM golang:<version>@sha256:<digest> AS go-sdk
```

Place that stage before the existing inbound-agent `FROM`. After the inbound-agent
`FROM`, add:

```dockerfile
COPY --from=go-sdk /usr/local/go /opt/go
ENV PATH="/opt/go/bin:${PATH}"
```

Confirm the selected SDK supports the agent image's Linux distribution and architecture.
Install packages as root during the image build and retain the final `USER jenkins`.

After editing the Dockerfile, wait for the agent to become idle, then rebuild:

```bash
docker compose -f compose.agent.yaml build agent
```

The build must finish without package, checksum, or compatibility errors. Apply the
new image and inspect the connection logs:

```bash
docker compose -f compose.agent.yaml up -d --no-build agent
docker compose -f compose.agent.yaml logs --tail 50 agent
```

When using the network overlay, include it in the recreation command:

```bash
docker compose -f compose.agent.yaml -f compose.agent.network.yaml up -d --no-build agent
```

Confirm `Connected` in the logs and check the installed tool inside the agent:

```bash
docker compose -f compose.agent.yaml exec agent make --version
docker compose -f compose.agent.yaml exec agent dotnet --list-sdks
docker compose -f compose.agent.yaml exec agent go version
```

Run only the checks for installed tools. Each must report the intended version;
complete verification with the job that needs the tool.

## Optional external-service networks

The base controller and agent require no project-specific external networks. Attach
the component that performs the external request:

| Request origin | Overlay | Service attachment |
| --- | --- | --- |
| Agent build step | `compose.agent.network.yaml` | `services.agent.networks` |
| Controller feature or plugin | `compose.controller.network.yaml` | `services.controller.networks` |

Each overlay applies on the host running its role. Configure both when both components
need access to services on their respective hosts.

### Prerequisites and configuration

The external service must be running on the same Docker host and attached to an existing
network. It must listen on the container port used by the integration. The Jenkins role
must already have its required `.env`, data, and secret settings.

List available networks:

```bash
docker network ls
```

Inspect the service container's network names and aliases, replacing `SERVICE_CONTAINER_NAME`:

```bash
docker inspect SERVICE_CONTAINER_NAME --format '{{json .NetworkSettings.Networks}}'
```

In the selected overlay, set `networks.external-services.name` to the existing network
name. The generic template uses `replace-with-existing-network`, which must be replaced
before startup. Network names belong in the overlay, not `.env`.

For multiple networks, declare each network under `networks` and attach the selected
service to each declaration under `services.agent.networks` or
`services.controller.networks`. Services sharing one network need one attachment.
Preserve deployment-specific overlay edits during setup updates.

### Agent commands

Run from the setup directory on the agent host. Validate before applying; `config --quiet`
must exit with no errors. Wait for the agent to have no active builds before `up`, which
can recreate it and interrupt its connection:

```bash
docker compose -f compose.agent.yaml -f compose.agent.network.yaml config --quiet
docker compose -f compose.agent.yaml -f compose.agent.network.yaml up -d agent
```

Check the connection and network membership:

```bash
docker compose -f compose.agent.yaml -f compose.agent.network.yaml logs --tail 50 agent
docker inspect jenkins-agent-1 --format '{{json .NetworkSettings.Networks}}'
```

Confirm `WebSocket connection open`, `Connected`, and the expected network names.

### Controller commands

Run from the setup directory on the controller host. Validate before applying. Schedule
an idle maintenance window: `up` can recreate the controller and cause a brief outage.
The existing data mount remains in use:

```bash
docker compose -f compose.yaml -f compose.controller.network.yaml config --quiet
docker compose -f compose.yaml -f compose.controller.network.yaml up -d --wait --wait-timeout 300 controller
```

Confirm startup reports a healthy controller, then inspect its network membership:

```bash
docker inspect jenkins-controller-1 --format '{{json .NetworkSettings.Networks}}'
```

### Connection verification

Verify the actual job or controller feature that uses the external service. Network
membership alone does not prove that the address, credentials, or operation works.
Use the same overlay selection for subsequent `up` commands to retain the attachments.
The overlay attaches to existing networks; it does not create networks or start external
services. Configure service addresses and credentials in the jobs that use them. Containers
started by a job need their own network attachments; they do not inherit the agent's networks.
Docker bridge networks connect containers on one host. For services on other hosts, use
reachable service addresses through the appropriate LAN, VPN, or HTTPS endpoint.

## Operations

Run only the commands for the role installed on the host:

```bash
docker compose ps
docker compose logs --tail 50 controller
docker compose stop controller
```

```bash
docker compose -f compose.agent.yaml ps
docker compose -f compose.agent.yaml logs --tail 50 agent
docker compose -f compose.agent.yaml stop agent
```

Compose uses project name `jenkins`, network `jenkins-network`, and controller named
volume `jenkins-controller-home`, independent of the setup directory name. A configured
controller host directory replaces the named-volume mount. Each file selects one role.
Avoid `--remove-orphans` when both roles share a host. Container replacement preserves
mounted data. `down --volumes` deletes named volumes; it is not a routine stop command.

## Controller migration

1. Validate the role configurations. Confirm the agent has no active builds and
   schedule a controller outage. Preserve the exact source controller image;
   do not combine migration with a Jenkins or plugin upgrade.
2. Stop the source controller. Archive its complete Jenkins home with numeric
   ownership, permissions, and hidden files preserved. Include jobs, users, plugins,
   history, node configuration, credentials, `secrets/master.key`, and
   `secrets/hudson.util.Secret`. Save its image with `docker image save`.
3. Transfer the shared setup files and image/data archives using `scp` to the chosen
   destination. Exclude the source `.env`, agent secret, and workspace from shared
   setup files. Protect credential-bearing archives with mode `0600` and their
   parent directory with mode `0700`. Compare SHA-256 checksums before restoration.
4. Configure the destination controller's `.env` and prepare an empty data directory.
   Restore the full Jenkins home, preserving ownership and permissions. Load the
   saved image with `docker image load`.
5. Validate and start the destination controller:

   ```bash
   docker compose config --quiet
   docker compose up -d --no-build --wait --wait-timeout 300 controller
   ```

6. Verify existing-account login, jobs, history, plugins, node settings, and zero
   controller executors. Update the Jenkins instance address in system configuration.
   Check HTTPS redirects and reverse-proxy diagnostics.
7. Update `JENKINS_URL` on the agent host and recreate the agent using its selected
   Compose files. Verify the WebSocket connection and online node. Verify credentials
   through intended use without displaying values. Trigger builds with approval.

Keep the source controller stopped, with its data and a protected backup retained
until acceptance. Do not run both controller copies during cutover. To roll back
before destination-side changes, stop the destination controller, start the source,
restore the agent's previous address, and recreate the agent. Reconcile destination
changes before a later rollback. Store a protected backup outside the controller host.
