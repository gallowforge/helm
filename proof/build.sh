#!/usr/bin/env bash
# Compiles one test binary per package, with the real clock, so that no go
# command runs later while the clock is moved.
set -euo pipefail

PKGS="./internal/tlsutil/... ./pkg/registry/... ./pkg/getter/... ./pkg/repo/... ./pkg/pusher/... ./pkg/downloader/... ./pkg/provenance/... ./pkg/cmd/..."

mkdir -p /tmp/bin /tmp/out
go version | tee /tmp/out/go-version.txt
git rev-parse HEAD | tee /tmp/out/commit.txt

: > /tmp/bin/list.tsv
i=0
# shellcheck disable=SC2086
go list -f '{{if or .TestGoFiles .XTestGoFiles}}{{.ImportPath}} {{.Dir}}{{end}}' $PKGS | while read -r pkg dir; do
  i=$((i + 1))
  go test -c -vet=off -o "/tmp/bin/$i.test" "$pkg"
  if [ -f "/tmp/bin/$i.test" ]; then
    printf '%s\t%s\t%s\n' "$i" "$pkg" "$dir" >> /tmp/bin/list.tsv
  fi
done
echo "test binaries: $(wc -l < /tmp/bin/list.tsv)"
cut -f2 /tmp/bin/list.tsv | tee /tmp/out/packages.txt

# A tiny program that prints the time as a Go binary sees it.
mkdir -p /tmp/probe
cat > /tmp/probe/main.go <<'GO'
package main

import (
	"fmt"
	"time"
)

func main() {
	fmt.Println("a Go binary sees time.Now() =", time.Now().UTC().Format(time.RFC3339))
}
GO
(cd /tmp/probe && { [ -f go.mod ] || go mod init probe >/dev/null 2>&1; } && go build -o /tmp/bin/probe .)
/tmp/bin/probe
