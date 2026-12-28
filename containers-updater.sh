#!/bin/sh
# Actualiza proyectos docker compose y registra qué cambió.
#
# sudo install -m 755 containers-updater.sh /usr/local/bin/
# sudo /usr/local/bin/containers-updater.sh
# sudo cat /var/log/containers-updater.log
#
# sudo crontab -e
# 0 4 * * * /usr/local/bin/containers-updater.sh
#

PATH="${EXTRA_PATH:+$EXTRA_PATH:}/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
PROYECTOS="${PROYECTOS:-/opt/proyecto1 /opt/proyecto2}" # Directorio de cada proyecto docker compose
LOG="${LOG:-/var/log/containers-updater.log}"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }

[ "$(id -u)" -eq 0 ] || { echo "ERROR: este script debe ejecutarse como root" >&2; exit 1; }

directorio_seguro() {
  dir="$1"
  [ -d "$dir" ] || return 1

  hallazgo=$(find "$dir" \
    \( ! -user root -o -perm -0020 -o -perm -0002 \) \
    -print -quit 2>/dev/null)
  [ -z "$hallazgo" ]
}

# Una línea por servicio: servicio|imagen|id|versión
foto() {
  ids=$(docker compose ps -a -q 2>>"$LOG") || return 1
  [ -z "$ids" ] && return 0
  docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}|{{.Config.Image}}|{{.Image}}|{{index .Config.Labels "org.opencontainers.image.version"}}' $ids 2>>"$LOG" | sort -u
}

# Texto legible a partir de imagen, id y versión
describe() {
  corto=$(echo "${2#sha256:}" | cut -c1-12)
  echo "$1 [versión ${3:-no indicada}, id $corto]"
}

for dir in $PROYECTOS; do
  nombre=$(basename "$dir")
  cd "$dir" 2>/dev/null || { log "[$nombre] ERROR: no existe $dir"; continue; }
  if ! directorio_seguro "$dir"; then
    log "[$nombre] ERROR: $dir no es seguro (debe pertenecer a root y no ser modificable por grupo/otros)"
    continue
  fi

  antes=$(foto) || { log "[$nombre] ERROR: no se pudo leer el estado"; continue; }
  docker compose pull -q >>"$LOG" 2>&1 || { log "[$nombre] ERROR en pull"; continue; }
  docker compose up -d >>"$LOG" 2>&1 || log "[$nombre] ERROR en up"
  despues=$(foto) || { log "[$nombre] ERROR: no se pudo leer el estado"; continue; }

  cambios=0
  while IFS='|' read -r servicio imagen id version; do
    [ -z "$servicio" ] && continue
    previo=$(echo "$antes" | awk -F'|' -v s="$servicio" '$1==s {print; exit}')
    if [ -z "$previo" ]; then
      log "[$nombre] NUEVO $servicio: $(describe "$imagen" "$id" "$version")"
      cambios=1
      continue
    fi
    IFS='|' read -r _ imagen_a id_a version_a <<FIN
$previo
FIN
    if [ "$id" != "$id_a" ]; then
      log "[$nombre] ACTUALIZADO $servicio: $(describe "$imagen_a" "$id_a" "$version_a") -> $(describe "$imagen" "$id" "$version")"
      cambios=1
    fi
  done <<FIN
$despues
FIN

  [ "$cambios" -eq 0 ] && log "[$nombre] Sin actualizaciones"
done