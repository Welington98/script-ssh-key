#!/usr/bin/env bash
#
# setup-ssh-user.sh — Cria/configura um usuário Linux com acesso por chave SSH.
#
# Uso:
#   sudo ./setup-ssh-user.sh -u <usuario> -k "<chave_publica>" [-s] [-g grupo1,grupo2]
#   sudo ./setup-ssh-user.sh -u <usuario> -f /caminho/id_ed25519.pub
#
# Ou via variáveis de ambiente:
#   sudo SSH_USER=deploy SSH_PUBLIC_KEY="ssh-ed25519 AAAA... user@host" ./setup-ssh-user.sh
#
# Opções:
#   -u  Nome do usuário                         (env: SSH_USER)
#   -k  Chave pública (texto)                   (env: SSH_PUBLIC_KEY)
#   -f  Arquivo com a chave pública             (env: SSH_PUBLIC_KEY_FILE)
#   -s  Concede sudo ao usuário                 (env: SSH_SUDO=true)
#   -n  Sudo sem senha (NOPASSWD); implica -s   (env: SSH_SUDO_NOPASSWD=true)
#   -g  Grupos extras, separados por vírgula    (env: SSH_GROUPS)
#   -l  Shell do usuário (padrão: /bin/bash)    (env: SSH_SHELL)
#   -p  Desativa login SSH por senha no servidor (env: SSH_DISABLE_PASSWORD=true)
#   -h  Ajuda

set -euo pipefail

# ---------- Variáveis (podem vir do ambiente) ----------
SSH_USER="${SSH_USER:-}"
SSH_PUBLIC_KEY="${SSH_PUBLIC_KEY:-}"
SSH_PUBLIC_KEY_FILE="${SSH_PUBLIC_KEY_FILE:-}"
SSH_SUDO="${SSH_SUDO:-false}"
SSH_SUDO_NOPASSWD="${SSH_SUDO_NOPASSWD:-false}"
SSH_GROUPS="${SSH_GROUPS:-}"
SSH_SHELL="${SSH_SHELL:-/bin/bash}"
SSH_DISABLE_PASSWORD="${SSH_DISABLE_PASSWORD:-false}"

# ---------- Funções ----------
log()  { printf '[INFO]  %s\n' "$*"; }
warn() { printf '[WARN]  %s\n' "$*" >&2; }
die()  { printf '[ERRO]  %s\n' "$*" >&2; exit 1; }

usage() { sed -n '3,21p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

# ---------- Argumentos ----------
while getopts ":u:k:f:g:l:snph" opt; do
  case "$opt" in
    u) SSH_USER="$OPTARG" ;;
    k) SSH_PUBLIC_KEY="$OPTARG" ;;
    f) SSH_PUBLIC_KEY_FILE="$OPTARG" ;;
    g) SSH_GROUPS="$OPTARG" ;;
    l) SSH_SHELL="$OPTARG" ;;
    s) SSH_SUDO=true ;;
    n) SSH_SUDO=true; SSH_SUDO_NOPASSWD=true ;;
    p) SSH_DISABLE_PASSWORD=true ;;
    h) usage 0 ;;
    :) die "Opção -$OPTARG exige um valor." ;;
    \?) die "Opção inválida: -$OPTARG (use -h)." ;;
  esac
done

# ---------- Validações ----------
[[ $EUID -eq 0 ]] || die "Execute como root (sudo)."

[[ -n "$SSH_USER" ]] || die "Informe o usuário (-u ou SSH_USER)."
[[ "$SSH_USER" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] \
  || die "Nome de usuário inválido: '$SSH_USER' (use minúsculas, números, _ ou -)."

if [[ -z "$SSH_PUBLIC_KEY" && -n "$SSH_PUBLIC_KEY_FILE" ]]; then
  [[ -r "$SSH_PUBLIC_KEY_FILE" ]] || die "Arquivo de chave não legível: $SSH_PUBLIC_KEY_FILE"
  SSH_PUBLIC_KEY="$(head -n1 "$SSH_PUBLIC_KEY_FILE")"
fi
[[ -n "$SSH_PUBLIC_KEY" ]] || die "Informe a chave pública (-k, -f, SSH_PUBLIC_KEY ou SSH_PUBLIC_KEY_FILE)."

# Remove espaços/CR nas pontas (chaves coladas do Windows trazem \r)
SSH_PUBLIC_KEY="$(printf '%s' "$SSH_PUBLIC_KEY" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

# Bloqueia chave privada colada por engano
[[ "$SSH_PUBLIC_KEY" != *"PRIVATE KEY"* ]] || die "Isso é uma chave PRIVADA. Use a chave pública (.pub)."

# Valida o formato da chave com ssh-keygen
tmp_key="$(mktemp)"
trap 'rm -f "$tmp_key"' EXIT
printf '%s\n' "$SSH_PUBLIC_KEY" > "$tmp_key"
fingerprint="$(ssh-keygen -l -f "$tmp_key" 2>/dev/null)" \
  || die "Chave pública inválida. Formato esperado: 'ssh-ed25519 AAAA... comentario'."

[[ -x "$SSH_SHELL" ]] || die "Shell não encontrado: $SSH_SHELL"

# ---------- Usuário ----------
if id "$SSH_USER" &>/dev/null; then
  log "Usuário '$SSH_USER' já existe — mantendo e atualizando a chave."
else
  log "Criando usuário '$SSH_USER'."
  useradd --create-home --shell "$SSH_SHELL" "$SSH_USER"
  # Sem senha definida: login só por chave
  passwd -l "$SSH_USER" >/dev/null
fi

# ---------- Grupos extras ----------
if [[ -n "$SSH_GROUPS" ]]; then
  IFS=',' read -ra groups <<< "$SSH_GROUPS"
  for g in "${groups[@]}"; do
    g="${g// /}"
    [[ -z "$g" ]] && continue
    if getent group "$g" >/dev/null; then
      usermod -aG "$g" "$SSH_USER"
      log "Adicionado ao grupo '$g'."
    else
      warn "Grupo '$g' não existe — ignorado."
    fi
  done
fi

# ---------- Sudo ----------
if [[ "$SSH_SUDO" == "true" ]]; then
  sudoers_file="/etc/sudoers.d/90-${SSH_USER}"
  if [[ "$SSH_SUDO_NOPASSWD" == "true" ]]; then
    rule="${SSH_USER} ALL=(ALL) NOPASSWD:ALL"
  else
    rule="${SSH_USER} ALL=(ALL) ALL"
    warn "Sudo com senha: defina uma senha com 'passwd $SSH_USER' (a conta foi criada sem senha)."
  fi
  tmp_sudo="$(mktemp)"
  printf '%s\n' "$rule" > "$tmp_sudo"
  if visudo -cf "$tmp_sudo" >/dev/null; then
    install -m 0440 -o root -g root "$tmp_sudo" "$sudoers_file"
    log "Sudo configurado em $sudoers_file."
  else
    rm -f "$tmp_sudo"
    die "Regra sudoers inválida — nada foi alterado."
  fi
  rm -f "$tmp_sudo"
fi

# ---------- Chave SSH ----------
user_home="$(getent passwd "$SSH_USER" | cut -d: -f6)"
user_group="$(id -gn "$SSH_USER")"
ssh_dir="${user_home}/.ssh"
auth_keys="${ssh_dir}/authorized_keys"

install -d -m 0700 -o "$SSH_USER" -g "$user_group" "$ssh_dir"
[[ -f "$auth_keys" ]] || install -m 0600 -o "$SSH_USER" -g "$user_group" /dev/null "$auth_keys"

# Compara só "tipo + chave" (ignora comentário) para evitar duplicatas
key_body="$(awk '{print $1" "$2}' <<< "$SSH_PUBLIC_KEY")"
if awk '{print $1" "$2}' "$auth_keys" | grep -qxF "$key_body"; then
  log "Chave já presente em $auth_keys — nada a fazer."
else
  printf '%s\n' "$SSH_PUBLIC_KEY" >> "$auth_keys"
  log "Chave adicionada em $auth_keys."
fi

chown "$SSH_USER:$user_group" "$auth_keys"
chmod 0600 "$auth_keys"

# SELinux (RHEL/Rocky/Alma): restaura o contexto correto
if command -v restorecon &>/dev/null; then
  restorecon -R "$ssh_dir" || true
fi

# ---------- Desativar login por senha ----------
disable_password_auth() {
  local sshd_bin cfg="/etc/ssh/sshd_config" dropin_dir="/etc/ssh/sshd_config.d"
  local dropin="${dropin_dir}/00-disable-password.conf" backup=""
  local marker="# gerenciado por setup-ssh-user.sh"
  local settings
  settings="$(printf '%s\n' "$marker" \
    "PasswordAuthentication no" \
    "KbdInteractiveAuthentication no" \
    "PermitEmptyPasswords no" \
    "PubkeyAuthentication yes")"

  sshd_bin="$(command -v sshd || echo /usr/sbin/sshd)"
  [[ -x "$sshd_bin" && -f "$cfg" ]] || { warn "OpenSSH server não encontrado — login por senha NÃO foi alterado."; return 0; }

  # O sshd usa o PRIMEIRO valor encontrado. Um drop-in "00-" vence outros (ex.: 50-cloud-init.conf),
  # desde que o Include esteja no topo do sshd_config (padrão em Debian/Ubuntu/RHEL 9+).
  if grep -qE "^[[:space:]]*Include[[:space:]]+${dropin_dir}/\*\.conf" "$cfg"; then
    install -d -m 0755 "$dropin_dir"
    printf '%s\n' "$settings" > "$dropin"
    chmod 0644 "$dropin"
    log "Configuração gravada em $dropin."
  elif grep -qF "$marker" "$cfg"; then
    log "sshd_config já contém a configuração deste script."
  else
    backup="${cfg}.bak.$(date +%Y%m%d%H%M%S)"
    cp -p "$cfg" "$backup"
    # Insere no topo para ter prioridade sobre linhas posteriores
    { printf '%s\n\n' "$settings"; cat "$backup"; } > "$cfg"
    log "Configuração inserida no topo de $cfg (backup: $backup)."
  fi

  # Valida antes de recarregar; desfaz em caso de erro
  if ! "$sshd_bin" -t 2>/dev/null; then
    if [[ -n "$backup" ]]; then cp -p "$backup" "$cfg"; else rm -f "$dropin"; fi
    die "sshd -t falhou — alteração desfeita, login por senha mantido."
  fi

  # Confere o valor efetivo
  local effective
  effective="$("$sshd_bin" -T 2>/dev/null | awk '$1=="passwordauthentication"{print $2}')"
  if [[ -n "$effective" && "$effective" != "no" ]]; then
    warn "PasswordAuthentication efetivo ainda é '$effective' (outra configuração tem prioridade). Verifique: sshd -T | grep -i password"
  fi

  # Recarrega o serviço (reload não derruba sessões abertas)
  if command -v systemctl &>/dev/null && systemctl is-active --quiet ssh 2>/dev/null; then
    systemctl reload ssh && log "Serviço 'ssh' recarregado."
  elif command -v systemctl &>/dev/null && systemctl is-active --quiet sshd 2>/dev/null; then
    systemctl reload sshd && log "Serviço 'sshd' recarregado."
  else
    warn "Não consegui recarregar o sshd automaticamente — recarregue manualmente para aplicar."
  fi
  log "Login SSH por senha desativado. NÃO feche esta sessão antes de testar o acesso por chave."
}

if [[ "$SSH_DISABLE_PASSWORD" == "true" ]]; then
  disable_password_auth
fi

# ---------- Resumo ----------
host_ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
log "Pronto."
log "Fingerprint: $fingerprint"
log "Teste o acesso: ssh ${SSH_USER}@${host_ip:-<ip-do-servidor>}"
