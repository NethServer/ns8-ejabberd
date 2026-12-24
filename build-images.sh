#!/bin/bash

#
# Copyright (C) 2022 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

# Terminate on error
set -e

# Prepare variables for later use
images=()
# The image will be pushed to GitHub container registry
repobase="${REPOBASE:-ghcr.io/nethserver}"
# Configure the image name
reponame="ejabberd"

# Create a new empty container image
container=$(buildah from scratch)

# Node.js 25+ no longer ships Corepack, install it from npm
# renovate: datasource=npm packageName=corepack
corepack_version=0.37.0

# Reuse existing nodebuilder-ejabberd container, to speed up builds
if ! buildah containers --format "{{.ContainerName}}" | grep -q nodebuilder-ejabberd; then
    echo "Pulling NodeJS runtime..."
    buildah from --name nodebuilder-ejabberd -v "${PWD}:/usr/src:Z" docker.io/library/node:26.15.1-slim
    buildah run nodebuilder-ejabberd sh -c "npm install -g corepack@${corepack_version} && corepack enable"
fi

echo "Build static UI files with node..."
buildah run \
    --workingdir=/usr/src/ui \
    --env="NODE_OPTIONS=--openssl-legacy-provider" \
    nodebuilder-ejabberd \
    sh -c "yarn install --immutable && yarn build"

# Add imageroot directory to the container image
buildah add "${container}" imageroot /imageroot
buildah add "${container}" ui/dist /ui
# Setup the entrypoint, ask to reserve one TCP port with the label and set a rootless container
buildah config --entrypoint=/ \
    --label="org.nethserver.authorizations=traefik@node:certadm node:fwadm cluster:accountconsumer" \
    --label="org.nethserver.min-core=3.20.1" \
    --label="org.nethserver.max-per-node=1" \
    --label="org.nethserver.tcp-ports-demand=0" \
    --label="org.nethserver.rootfull=0" \
    --label="org.nethserver.images=docker.io/ejabberd/ecs:26.09" \
    "${container}"
# Commit the image
buildah commit "${container}" "${repobase}/${reponame}"

# Append the image URL to the images array
images+=("${repobase}/${reponame}")

#
# NOTICE:
#
# It is possible to build and publish multiple images.
#
# 1. create another buildah container
# 2. add things to it and commit it
# 3. append the image url to the images array
#

#
# Setup CI when pushing to Github. 
# Warning! docker::// protocol expects lowercase letters (,,)
if [[ -n "${CI}" ]]; then
    # Set output value for Github Actions
    printf "::set-output name=images::%s\n" "${images[*],,}"
else
    # Just print info for manual push
    printf "Publish the images with:\n\n"
    for image in "${images[@],,}"; do printf "  buildah push %s docker://%s:%s\n" "${image}" "${image}" "${IMAGETAG:-latest}" ; done
    printf "\n"
fi
