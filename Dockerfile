# syntax=docker/dockerfile:1
FROM buildpack-deps:scm

# buildpack-deps:scm already includes: curl, wget, git, ca-certificates,
# gnupg, openssh-client. Install the few remaining tools we need plus
# tzdata and en_US.UTF-8 locale so containers match overseas workstation defaults.
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  sudo \
  jq \
  unzip \
  git-lfs \
  tzdata \
  locales \
  && sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen \
  && locale-gen en_US.UTF-8 \
  && ln -snf /usr/share/zoneinfo/America/Los_Angeles /etc/localtime \
  && echo "America/Los_Angeles" > /etc/timezone \
  && rm -rf /var/lib/apt/lists/*

ENV LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8 \
    LANGUAGE=en_US:en \
    TZ=America/Los_Angeles
