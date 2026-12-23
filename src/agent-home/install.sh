#!/bin/sh
# agent-home のインストール（イメージのビルド時に root で実行される）。
# 実際の配線はホストのファイルがマウントされている実行時に行う（init.sh / start.sh）。
# Claude Code（ネイティブ版）は、ここでコンテナのユーザーとして入れる。
set -eu

here=$(cd "$(dirname "$0")" && pwd)
dest=/usr/local/share/agent-home

mkdir -p "$dest"
install -m 755 "$here/scripts/init.sh" "$here/scripts/start.sh" "$dest/"
install -m 644 "$here/scripts/agent-home.cjs" "$here/vendor/smol-toml.cjs" "$here/vendor/LICENSE-smol-toml" "$dest/"

warn() { echo "agent-home: 警告: $*" >&2; }

# Claude Code のネイティブ版を、コンテナのユーザーで入れる。
# root で入れると、本体がコンテナのユーザーの書けない場所に置かれ、自動更新が失敗する。
# ネイティブ版は本体と更新の置き場（~/.local/bin、~/.local/share/claude）をそのユーザーのホームに持つので、
# 起動してからも自分で更新できる。
# 失敗しても警告だけにする（defaultFeatures で全部のコンテナに入るので、ビルドを止めると関係ないプロジェクトまで止まるため）。
install_claude() {
  user="${_REMOTE_USER:-root}"
  user_home="${_REMOTE_USER_HOME:-}"
  [ -n "$user_home" ] || user_home=$(getent passwd "$user" | cut -d: -f6)
  if [ -z "$user_home" ]; then
    warn "ユーザー $user のホームがわからないので、Claude Code を入れません"
    return 0
  fi

  if ! command -v curl >/dev/null 2>&1; then
    if command -v apt-get >/dev/null 2>&1; then
      apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends curl ca-certificates \
        && rm -rf /var/lib/apt/lists/*
    fi
  fi
  if ! command -v curl >/dev/null 2>&1; then
    warn "curl がないので、Claude Code を入れません"
    return 0
  fi

  # インストーラが設定（~/.claude、~/.claude.json）を書いても、イメージに残さない。
  # 残ると、init.sh がそれをリンクに置き換えるときに、コンテナを作るたびに退避のディレクトリができる。
  # ビルドの時点ではホストのマウントがないので、ここで消してよいのは、入れる前になかったものだけ。
  had_dir=0
  had_json=0
  [ -e "$user_home/.claude" ] && had_dir=1
  [ -e "$user_home/.claude.json" ] && had_json=1

  # curl が失敗しても bash は空の入力で成功して終わるので、本体ができたかで判定する
  if su - "$user" -c 'curl -fsSL https://claude.ai/install.sh | bash' && [ -x "$user_home/.local/bin/claude" ]; then
    ln -sfn "$user_home/.local/bin/claude" /usr/local/bin/claude
    echo "agent-home: Claude Code（ネイティブ版）を $user で入れました"
  else
    warn "Claude Code を入れられませんでした"
  fi

  [ "$had_dir" = 1 ] || rm -rf "$user_home/.claude"
  [ "$had_json" = 1 ] || rm -f "$user_home/.claude.json"
}
install_claude

# Codex のシステム層の設定。起動のたびに start.sh が、ホストの config.toml から MCP サーバーだけを書き出す。
# 実行時はコンテナのユーザーで書き込むので、そのユーザーの所有にしておく。
mkdir -p /etc/codex
[ -e /etc/codex/config.toml ] || : >/etc/codex/config.toml
chown "${_REMOTE_USER:-root}" /etc/codex/config.toml

echo "agent-home: インストールしました（$dest）"
