#!/bin/bash
set -e

# Only what ansible needs to run; general tools (git, tar, ...) come from deamen.general.install_dev_packages
# openssh-clients is needed for ansible to connect to remote hosts
# python3-libdnf5 is needed by the package module to use dnf5
ANSIBLE_PACKAGES="ansible ansible-lint openssh-clients pre-commit pipx sudo python3-libdnf5"
ANSIBLE_PIP_PACKAGES="detect-secrets molecule"
# Unpinned so each build picks up the latest collection releases
# deamen.ansible pulls in deamen.general, deamen.gpg, deamen.podman and deamen.ai as dependencies;
# deamen.proton installs the Proton Drive and Proton Pass CLIs
DEAMEN_COLLECTIONS=${DEAMEN_COLLECTIONS:-deamen.ansible deamen.proton}
# Ledger tools: git-crypt encrypts the ledger repository, uv installs the Beancount tools
LEDGER_PACKAGES="git-crypt uv"
# Pinned, unlike the collections: the image is rebuilt weekly, so bump these deliberately. Fedora's
# python3 is newer than the newest Python Beancount ships wheels for, and the image has no compiler,
# so uv installs the tools with its own Python
BEANCOUNT_PYTHON=3.13
BEANCOUNT_VERSION=3.2.3
BEANGULP_VERSION=0.2.0
BEANQUERY_VERSION=0.2.0
FAVA_VERSION=1.31

source "$(dirname "$0")/fedora_vars.sh"
IMAGE_TITLE=${IMAGE_TITLE:-fedora-codespace}
IMAGE_NAME=${IMAGE_NAME:-${REGISTRY_URL}/${IMAGE_TITLE}-${ARCH}}
# Non-root users the container runs as, all configured the same way (AUTHORS is the image label,
# not a user). The first one gets uid 1000 and owns the working directory
CONTAINER_USERS=${CONTAINER_USERS:-deamen rjdeamen}
read -r CONTAINER_USER _ <<< "${CONTAINER_USERS}"

# Build on the locally built fedora-init image so systemd runs as PID 1 (it creates the
# per-user /run directories the keyring needs). fedora-init is not published, so
# `make container.fedora-init` must run first.
ctr=$(eval "$INIT_CONTAINER")

set_container_annotations "$ctr"

add_packages $ctr ${ANSIBLE_PACKAGES}

# Add ~/.local/bin to PATH for all users
buildah run "$ctr" sh -c "echo 'export PATH=\$PATH:~/.local/bin' > /etc/profile.d/user_home_local_bin.sh"
buildah run "$ctr" chmod 0644 /etc/profile.d/user_home_local_bin.sh

# Install the published collections system-wide, then apply their playbooks to the container itself
buildah run "$ctr" ansible-galaxy collection install -p /usr/share/ansible/collections ${DEAMEN_COLLECTIONS}
ANSIBLE_PLAYBOOK=(ansible-playbook -i 'ansible-dev-container,' -c local -e ansible_python_interpreter=/usr/bin/python3)

# Install the Beancount tools system-wide for every user: each tool in its own environment under
# /opt/uv with a uv-managed Python, its commands in /usr/local/bin. beanquery and fava pin the same
# Beancount; beangulp (importers) goes in Beancount's environment
add_packages $ctr ${LEDGER_PACKAGES}
UV_ENV=(--env UV_PYTHON_INSTALL_DIR=/opt/uv/python --env UV_PYTHON_BIN_DIR=/opt/uv/python-bin
    --env UV_PYTHON_PREFERENCE=only-managed --env UV_TOOL_DIR=/opt/uv/tools
    --env UV_TOOL_BIN_DIR=/usr/local/bin --env UV_CACHE_DIR=/tmp/uv-cache)
buildah run "${UV_ENV[@]}" "$ctr" uv python install "${BEANCOUNT_PYTHON}"
buildah run "${UV_ENV[@]}" "$ctr" uv tool install --python "${BEANCOUNT_PYTHON}" \
    "beancount==${BEANCOUNT_VERSION}" --with "beangulp==${BEANGULP_VERSION}"
buildah run "${UV_ENV[@]}" "$ctr" uv tool install --python "${BEANCOUNT_PYTHON}" \
    "beanquery==${BEANQUERY_VERSION}" --with "beancount==${BEANCOUNT_VERSION}"
buildah run "${UV_ENV[@]}" "$ctr" uv tool install --python "${BEANCOUNT_PYTHON}" \
    "fava==${FAVA_VERSION}" --with "beancount==${BEANCOUNT_VERSION}"
buildah run "$ctr" rm -rf /tmp/uv-cache

# Create a user and set up their environment. Everything here is per user, so each user in
# CONTAINER_USERS gets the same configuration
setup_user() {
    local user="$1"

    # Create the user and allow passwordless sudo
    buildah run "$ctr" useradd -m "${user}"
    buildah run "$ctr" sh -c "echo '${user} ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/${user}"
    buildah run "$ctr" chmod 0440 /etc/sudoers.d/${user}

    # Set up the full Ansible dev environment as the user (dev packages, git prompt, aliases, ~/Prj,
    # Copilot CLI, podman, Claude Code, linear-cli and its skill in ~/.claude/skills/linear-cli); system-wide tasks
    # escalate through the passwordless sudo above. The dotfiles that `chezmoi init --apply deamen` deploys at runtime
    # do not include skills/linear-cli, so the skill survives it
    buildah run --user "${user}" --env HOME="/home/${user}" --workingdir "/home/${user}" "$ctr" \
        "${ANSIBLE_PLAYBOOK[@]}" -e install_molecule_via_pip=false \
        deamen.ansible.configure_ansible_development_env
    # Install GPG and deploy gpg-agent.conf for the user. Never import a key here: the image is public,
    # so keys are imported at runtime by running the same playbook against the container
    buildah run --user "${user}" --env HOME="/home/${user}" --workingdir "/home/${user}" "$ctr" \
        "${ANSIBLE_PLAYBOOK[@]}" -e config_gpg_user="${user}" -e config_gpg_import_secret_key=false \
        -e config_gpg_import_public_key=false deamen.gpg.configure_gpg_for_user
    # Install himalaya into ~/.local/bin with an example config.toml. The playbook targets the implicit
    # localhost; set the real account and create the GPG password file at runtime by rerunning it with -e
    buildah run --user "${user}" --env HOME="/home/${user}" --workingdir "/home/${user}" "$ctr" \
        ansible-playbook -e ansible_python_interpreter=/usr/bin/python3 deamen.general.install_himalaya
    # Install a stateless gnome-keyring Secret Service for the user: unlocked interactively with
    # keyring-unlock after logging in. The bus and the keyring live in /run/user/<uid> (tmpfs), created at
    # boot through /etc/tmpfiles.d, so nothing is persisted and no password is stored anywhere
    buildah run --user "${user}" --env HOME="/home/${user}" --workingdir "/home/${user}" "$ctr" \
        ansible-playbook -e ansible_python_interpreter=/usr/bin/python3 deamen.general.configure_keyring
    # The role writes /etc/tmpfiles.d/keyring.conf for one user only, so move it to a per-user file
    # before the next user's run overwrites it
    buildah run "$ctr" mv /etc/tmpfiles.d/keyring.conf "/etc/tmpfiles.d/keyring-${user}.conf"
    # Install the Proton Drive CLI into ~/.local/bin and export PROTON_DRIVE_CREDENTIALS_STORE=keychain from
    # ~/.bashrc.d, so its session lives in the gnome-keyring Secret Service set up above (through libsecret), not in
    # a plaintext auth-session.json. Sign in at runtime with keyring-unlock, then "proton-drive auth login". The
    # keyring is reset on every container start, so both are needed again after a restart
    buildah run --user "${user}" --env HOME="/home/${user}" --workingdir "/home/${user}" "$ctr" \
        ansible-playbook -e ansible_python_interpreter=/usr/bin/python3 -e proton_drive_cli_credentials_store=keychain \
        deamen.proton.install_proton_drive_cli
    # Install the Proton Pass CLI into ~/.local/bin and export PROTON_PASS_KEY_PROVIDER=keyring from ~/.bashrc.d,
    # so its session key lives in the gnome-keyring Secret Service set up above, not in a plaintext local.key.
    # Sign in at runtime with keyring-unlock, then "pass-cli login". The keyring is reset on every container
    # start, so both are needed again after a restart
    buildah run --user "${user}" --env HOME="/home/${user}" --workingdir "/home/${user}" "$ctr" \
        ansible-playbook -e ansible_python_interpreter=/usr/bin/python3 -e proton_pass_cli_key_provider=keyring \
        deamen.proton.install_proton_pass_cli

    CONTAINER_USER="${user}" install_pipx_packages $ctr ${ANSIBLE_PIP_PACKAGES}
}

for user in ${CONTAINER_USERS}; do
    setup_user "${user}"
done

# Set the working directory. The default user stays root because systemd (PID 1) must run as
# root; open shells as a user with `podman exec -u ${CONTAINER_USER} ...`
buildah config --workingdir "/home/${CONTAINER_USER}" "$ctr"

# Keep the fedora-init entrypoint (/sbin/init) and clear the inherited CMD so podman run does
# not pass a command to init. Start the container without a command:
#   podman run -d --name codespace <image>
# then open shells with "podman exec -it -u deamen codespace bash -l" (or -u rjdeamen) and run keyring-unlock
buildah config --cmd '' "$ctr"

commit_and_squash $ctr ${IMAGE_NAME}

# Remove the container after committing the image
buildah rm $ctr
