// Use the same validated rotation implementation as the Python entry point.
// No credentials in source/argv, no automatic broadcasts or blind retries.
const { spawnSync } = require("node:child_process");
const path = require("node:path");

if (require.main === module) {
  const result = spawnSync(process.env.PYTHON || "python3", [
    path.join(__dirname, "rotate_wallet_tg_ready.py"),
  ], { stdio: "inherit", shell: false });
  if (result.error) {
    console.error("Не удалось запустить Python. Установите зависимости из requirements.txt.");
    process.exitCode = 1;
  } else {
    process.exitCode = result.status === null ? 1 : result.status;
  }
}
