# Persistent Mesa shader cache configuration for interactive login shells.
# Uses per-user $XDG_CACHE_HOME/mesa_shader_cache when HOME is writable,
# falling back to /var/cache/mesa_shader_cache for headless/service shells.
export MESA_SHADER_CACHE_DISABLE=false
export MESA_SHADER_CACHE_MAX_SIZE=1G
if [ -z "${MESA_SHADER_CACHE_DIR:-}" ]; then
    if [ -n "${XDG_CACHE_HOME:-}" ]; then
        export MESA_SHADER_CACHE_DIR="${XDG_CACHE_HOME}/mesa_shader_cache"
    elif [ -n "${HOME:-}" ] && [ -w "${HOME}" ]; then
        export MESA_SHADER_CACHE_DIR="${HOME}/.cache/mesa_shader_cache"
    else
        export MESA_SHADER_CACHE_DIR="/var/cache/mesa_shader_cache"
    fi
fi
