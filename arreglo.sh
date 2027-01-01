#!/usr/bin/env bash
# Aplica el arreglo de -20970 y -29004 a un codigo de SideStore. Correr desde la carpeta de SideStore.
set -euo pipefail
BASE=752d1ef602aa792a432ffa1e71646dc1ecf7363c
PR14=8f2154754f7b8f3d86ece34a1afb14be4ca63c62

# Si el codigo ya trae su propio arreglo (LiveContainer desde el 29/12/2026), no tocar nada
if [ -f Dependencies/SideSign/Sources/Anisette/SignInFailover.swift ]; then
  echo "Este codigo ya trae el arreglo de login: no se aplica el parche."
  exit 0
fi

# -20970: PR 14 de SideSign (se saltea si el codigo ya lo trae)
if ! grep -q '"capp"' Dependencies/SideSign/Sources/DeveloperPortal/Authentication.swift; then
  git -C Dependencies/SideSign fetch -q origin "$BASE" "$PR14"
  git -C Dependencies/SideSign diff "$BASE" "$PR14" | git -C Dependencies/SideSign apply --3way
fi

# -20970 (iloader 2.4.9 指纹对齐): 仅替换三处身份字段，不动 UA 里的 (com.apple.dt.Xcode/...) 与 DeveloperServices.userAgent
python3 - <<'PY'
from pathlib import Path

root = Path("Dependencies/SideSign/Sources")
changed = 0
for path in sorted(root.rglob("*.swift")):
    orig = path.read_text()
    lines = []
    for line in orig.splitlines(keepends=True):
        new_line = line
        if "C02000000000" in new_line:
            new_line = new_line.replace("C02000000000", "C02000010000")
        if '"com.apple.dt.Xcode"' in new_line:
            new_line = new_line.replace('"com.apple.dt.Xcode"', '"me.nabdev.isideload"')
        if any(k in new_line for k in ("X-Apple-Client-App-Name", "clientAppName", '"capp"')):
            new_line = new_line.replace('"Xcode"', '"isideload"')
        if new_line != line:
            print(f"[patch-20970] {path}: {line.strip()}  -->  {new_line.strip()}")
            changed += 1
        lines.append(new_line)
    if lines and "".join(lines) != orig:
        path.write_text("".join(lines))

assert changed > 0, "未匹配到任何需要替换的字段，请检查 SideSign 源码"
print(f"[patch-20970] 共替换 {changed} 处")
PY

# -29004: reintentar con una identidad nueva
python3 - <<'PY'
def cambiar(ruta, viejo, nuevo):
    texto = open(ruta).read()
    assert texto.count(viejo) == 1, f"No encontre el lugar a cambiar en {ruta}: {viejo!r}"
    open(ruta, "w").write(texto.replace(viejo, nuevo))

# -29004: si Apple rechaza la identidad, crear otra (idea de Project516/SideStore#1)
cambiar("SideStore/Core/Anisette/AnisetteConfigManager.swift",
        "    private nonisolated var configFileURL: URL {\n",
        "    public nonisolated func resetIdentity() {\n"
        "        anisetteAdiBlob = nil\n"
        "        anisetteIdentifier = nil\n"
        "        SideSign.AnisetteDataManager.shared.clearCache()\n"
        "    }\n\n"
        "    private nonisolated var configFileURL: URL {\n")
op = "SideStore/Core/Operations/StandaloneOperations/SignInOperation.swift"
cambiar(op, "try await self.signIn(appleID: appleID, password: password)\n",
            "try await self.signInWithRetry(appleID: appleID, password: password)\n")
cambiar(op, "    private func signIn(appleID: String, password: String) async throws -> (ALTAccount, ALTAppleAPISession) {\n",
"""    private func signInWithRetry(appleID: String, password: String) async throws -> (ALTAccount, ALTAppleAPISession) {
        for attempt in 1..<6 {
            do {
                return try await self.signIn(appleID: appleID, password: password)
            } catch ALTServerError.underlyingError(code: -29004, message: _) {
                if self.isCancelled { throw OperationError.cancelled }
                self.debugLog("[SignInOperation] identidad rechazada \\(attempt), probando otra")
                AnisetteConfigManager.shared.resetIdentity()
                try await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        return try await self.signIn(appleID: appleID, password: password)
    }

    private func signIn(appleID: String, password: String) async throws -> (ALTAccount, ALTAppleAPISession) {
""")
PY
