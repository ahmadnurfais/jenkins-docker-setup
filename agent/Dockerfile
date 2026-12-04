FROM docker:29.0.0-cli AS docker-cli

FROM jenkins/inbound-agent:jdk21@sha256:4cdc9b77a15b2e04949bece53129e0f3cb142d4589f38ed5229abaf2d37641dc

USER root

COPY --from=docker-cli /usr/local/bin/docker /usr/local/bin/docker

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        openssh-client \
        python3 \
        xz-utils \
        libicu-dev \
        libssl-dev \
        zlib1g \
    && rm -rf /var/lib/apt/lists/*

RUN curl \
        --fail --silent --show-error --location \
        https://nodejs.org/dist/v24.20.0/node-v24.20.0-linux-x64.tar.xz \
        --output /tmp/node.tar.xz \
    && printf '%s  %s\n' \
        '2f2c0da162318f0de47665410c7c8c2ed3d36c8f3105de4bbc61176c70a7cbf2' \
        '/tmp/node.tar.xz' \
        | sha256sum --check - \
    && tar \
        --extract --xz \
        --file /tmp/node.tar.xz \
        --directory /usr/local \
        --strip-components=1 \
    && rm /tmp/node.tar.xz \
    && npm install --global pnpm@11.24.0

ENV DOTNET_ROOT=/opt/dotnet
ENV PATH="/opt/dotnet:/home/jenkins/.dotnet/tools:${PATH}"
ENV DOTNET_CLI_TELEMETRY_OPTOUT=1
ENV DOTNET_NOLOGO=1

RUN mkdir -p /opt/dotnet \
    && curl \
        --fail --silent --show-error --location \
        https://builds.dotnet.microsoft.com/dotnet/Sdk/10.0.400/dotnet-sdk-10.0.400-linux-x64.tar.gz \
        --output /tmp/dotnet.tar.gz \
    && printf '%s  %s\n' \
        '1033977dd837150e0814cf0c5d5b17ceb63925fda7ba2158b47258a4bd7c048cf82eac3bc1166f3146f53124a3f5fba09db1de1260d2ce96399860303b404b48' \
        '/tmp/dotnet.tar.gz' \
        | sha512sum --check - \
    && tar \
        --extract --gzip \
        --file /tmp/dotnet.tar.gz \
        --directory /opt/dotnet \
    && rm /tmp/dotnet.tar.gz \
    && node --version \
    && pnpm --version \
    && dotnet --version \
    && python3 --version

COPY --chmod=0555 start-agent.sh /usr/local/bin/start-build-agent

USER jenkins
WORKDIR /home/jenkins/agent
ENTRYPOINT ["/usr/local/bin/start-build-agent"]
