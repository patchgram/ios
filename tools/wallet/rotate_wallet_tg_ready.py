"""WalletTg mainnet rotation; never sends on import. Requires requirements.txt.

Recovery format for Patchgram: original-anchor-hex current-signing-hex.
Keep the original anchor across EVERY rotation. A signing seed alone cannot
derive the original address. No private material is sent to an RPC provider.
"""
import base64
import getpass
import hashlib
import json
import os
import re
import stat
import sys
import time
from pathlib import Path

import requests
from nacl.signing import SigningKey
from tonsdk.boc import Cell
from tonsdk.contract import Contract
from tonsdk.utils import Address

API = "https://toncenter.com/api/v2"
SUBWALLET_ID = 0x7FFF7F11
# WalletTg accounts contain the trampoline, not config[-123]'s implementation.
CODE_BOC = "te6ccgEBAQEAGgAAMP8AIJgh10mDCLnyQN+Ahfgz0O0eIO1T2Q=="
CODE_HASH = "9149ae51c1e4689710cebf7830297b16acfbadb363a920a537893e7ffeeca768"


def seed_from_hex(value):
    value = value.strip()
    if value[:2].lower() == "0x":
        value = value[2:]
    if not re.fullmatch(r"(?:[0-9a-fA-F]{64}|[0-9a-fA-F]{128})", value):
        raise ValueError("Нужны 64 или 128 HEX-символов Ed25519")
    raw = bytes.fromhex(value)
    signer = SigningKey(raw[:32])
    if len(raw) == 64 and raw[32:] != signer.verify_key.encode():
        raise ValueError("Публичная половина ключа не совпадает с seed")
    return signer


def parse_secret(value):
    tokens = value.split()
    if len(tokens) not in (1, 2):
        raise ValueError("Введите исходный HEX или исходный HEX и текущий HEX через пробел")
    anchor = seed_from_hex(tokens[0])
    return anchor, seed_from_hex(tokens[-1])


def anchor_address(anchor):
    data = Cell()
    data.bits.write_uint(0, 8)  # revision
    data.bits.write_uint(0, 32)  # initial seqno
    data.bits.write_uint(SUBWALLET_ID, 32)
    data.bits.write_bytes(anchor.verify_key.encode())
    state = Cell()
    state.bits.write_uint(0b00110, 5)  # code and data refs
    state.refs = [Cell.one_from_boc(base64.b64decode(CODE_BOC)), data]
    return "0:" + state.bytes_hash().hex()


def build_rotation(address, current, replacement, seqno, valid_until):
    if current.verify_key == replacement.verify_key:
        raise ValueError("Новый ключ должен отличаться от действующего")
    if not (0 <= seqno < 2**32 and 0 <= valid_until < 2**32):
        raise ValueError("Некорректный seqno или срок действия")
    addr = Address(address)
    proof = Cell()
    proof.bits.write_uint(0x4B45595F524F544154494F4E, 96)
    proof.bits.write_int(addr.wc, 8)
    proof.bits.write_bytes(addr.hash_part)
    proof_signature = Cell()
    proof_signature.bits.write_bytes(replacement.sign(proof.bytes_hash()).signature)
    mask = hashlib.sha256(replacement.encode() + b"keyChangeSaltV1").digest()
    encrypted = Cell()
    encrypted.bits.write_bytes(bytes(a ^ b for a, b in zip(current.encode(), mask)))
    request = Cell()
    for value in (0xFBBA99C8, SUBWALLET_ID, valid_until, seqno):
        request.bits.write_uint(value, 32)
    request.bits.write_bytes(replacement.verify_key.encode())
    request.refs = [proof_signature, encrypted]
    body = Cell()
    body.bits.write_bytes(current.sign(request.bytes_hash()).signature)
    body.write_cell(request)
    header = Contract.create_external_message_header(address)
    message = Contract.create_common_msg_info(header, body=body)
    return base64.b64encode(message.to_boc(False)).decode()


def save_exclusive(path, record):
    """Durably save keys BEFORE submission, never overwrite an earlier backup."""
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as stream:
        json.dump(record, stream, indent=2)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())
    directory = os.open(path.parent, os.O_RDONLY)
    try:
        os.fsync(directory)
    finally:
        os.close(directory)


def load_private(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(fd) as stream:
        metadata = os.fstat(stream.fileno())
        if not stat.S_ISREG(metadata.st_mode) or metadata.st_mode & 0o077:
            raise ValueError("Файл восстановления должен быть обычным файлом с правами 600")
        if metadata.st_uid != os.getuid() or metadata.st_size > 8192:
            raise ValueError("Некорректный файл восстановления")
        return json.load(stream)


class Rpc:
    def __init__(self):
        self.session = requests.Session()
        if os.getenv("TONCENTER_API_KEY"):
            self.session.headers["X-API-Key"] = os.environ["TONCENTER_API_KEY"]

    def call(self, method, params):
        time.sleep(1.2)
        # Never expose server bodies, signed messages or exception request data.
        try:
            response = self.session.post(f"{API}/{method}", json=params, timeout=25)
            if response.status_code != 200:
                raise RuntimeError(f"{method}: HTTP {response.status_code}")
            result = response.json()
            if result.get("ok") is not True:
                raise RuntimeError(f"{method}: сервер отклонил запрос")
            return result["result"]
        except (requests.RequestException, ValueError, KeyError):
            raise RuntimeError(f"{method}: не удалось получить корректный ответ") from None

    def getter(self, address, name):
        result = self.call("runGetMethod", {"address": address, "method": name, "stack": []})
        try:
            if result["exit_code"] != 0 or len(result["stack"]) != 1 or result["stack"][0][0] != "num":
                raise ValueError()
            value = int(result["stack"][0][1], 0)
            limit = 2**256 if name == "get_public_key" else 2**32
            if not 0 <= value < limit:
                raise ValueError()
            return value
        except (ValueError, KeyError, TypeError, IndexError):
            raise RuntimeError(f"Некорректный результат {name}") from None


def main():
    if not sys.stdin.isatty():
        raise RuntimeError("Запустите в интерактивном терминале; ключи вводятся скрыто")
    try:
        address = Address(input("Адрес кошелька MAINNET UQ/EQ: ").strip())
    except Exception:
        raise ValueError("Некорректный адрес кошелька") from None
    if address.is_test_only or address.wc != 0:
        raise ValueError("Скрипт поддерживает только mainnet, workchain 0")
    raw_address = f"0:{address.hash_part.hex()}"
    rpc = Rpc()
    info = rpc.call("getAddressInformation", {"address": raw_address})
    if info.get("state") != "active" or not info.get("code"):
        raise RuntimeError("Нужен активный WalletTg")
    try:
        code_hash = Cell.one_from_boc(base64.b64decode(info["code"], validate=True)).bytes_hash().hex()
    except Exception:
        raise RuntimeError("Некорректный код контракта") from None
    if code_hash != CODE_HASH or rpc.getter(raw_address, "get_subwallet_id") != SUBWALLET_ID:
        raise RuntimeError("Это не поддерживаемый WalletTg mainnet")
    current_pub = rpc.getter(raw_address, "get_public_key")
    pending = Path.home() / f"wallet_rotation_{address.hash_part.hex()}.pending.json"
    if pending.exists() or pending.is_symlink():
        record = load_private(pending)
        anchor, candidate = parse_secret(record["recovery_keys"])
        if record["address"] != raw_address or anchor_address(anchor) != raw_address:
            raise ValueError("Файл восстановления относится к другому адресу")
        if current_pub == int.from_bytes(candidate.verify_key.encode(), "big"):
            print(f"Смена подтверждена. Ключи восстановления: {pending}")
            archive = pending.with_name(pending.name.replace(".pending.json", f".{candidate.verify_key.encode().hex()}.confirmed.json"))
            # Hard-link creation is exclusive: never overwrite a previous backup.
            os.link(pending, archive, follow_symlinks=False)
            pending.unlink()
            print(f"Сохранено: {archive}")
            return
        raise RuntimeError("Есть незавершённая ротация. Файл сохранён; повторная отправка запрещена. Проверьте сеть и сохранённые ключи")

    anchor, current = parse_secret(getpass.getpass("Исходный HEX [текущий HEX после ротации], скрытый ввод: "))
    if anchor_address(anchor) != raw_address:
        raise ValueError("Исходный ключ не определяет этот адрес. Нужен исходный ключ, а не только текущий")
    if current_pub != int.from_bytes(current.verify_key.encode(), "big"):
        raise ValueError("Текущий ключ не совпадает с ключом в блокчейне")
    replacement = SigningKey.generate()
    while replacement.verify_key in (current.verify_key, anchor.verify_key):
        replacement = SigningKey.generate()
    seqno = rpc.getter(raw_address, "seqno")
    print(f"Адрес останется прежним: {raw_address}")
    print("Будут сохранены исходный, прежний и новый ключи. Потребуется комиссия TON.")
    if input("Для смены ключа в MAINNET введите ROTATE: ").strip() != "ROTATE":
        print("Отменено")
        return
    # Re-read after the interactive pause, then persist before any broadcast.
    if rpc.getter(raw_address, "get_public_key") != current_pub or rpc.getter(raw_address, "seqno") != seqno:
        raise RuntimeError("Состояние изменилось; ничего не отправлено")
    valid_until = int(time.time()) + 300
    boc = build_rotation(raw_address, current, replacement, seqno, valid_until)
    save_exclusive(pending, {
        "version": 1, "network": "mainnet", "address": raw_address,
        "seqno": seqno, "valid_until": valid_until,
        "previous_recovery_keys": anchor.encode().hex() + " " + current.encode().hex(),
        "recovery_keys": anchor.encode().hex() + " " + replacement.encode().hex(),
    })
    print(f"Резервная копия сохранена с правами 600: {pending}")
    try:
        rpc.call("sendBocReturnHash", {"boc": boc})
    except RuntimeError:
        print("Результат отправки неизвестен. Проверяем ключ в сети; повторной отправки не будет.")
    expected = int.from_bytes(replacement.verify_key.encode(), "big")
    for _ in range(18):
        time.sleep(5)
        try:
            if rpc.getter(raw_address, "get_public_key") == expected:
                print(f"Смена подтверждена, адрес сохранён. Для импорта используйте recovery_keys из {pending}")
                print("Повторный запуск подтвердит операцию и архивирует резервную копию, не отправляя новую.")
                return
        except RuntimeError:
            continue
    print(f"Смена пока НЕ подтверждена. Сохраните файл {pending} и оба комплекта ключей. Повторный запуск только проверит состояние.")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, RuntimeError) as error:
        print(f"ОШИБКА: {error}")
        sys.exit(1)
    except (OSError, KeyError, TypeError, EOFError, KeyboardInterrupt):
        print("Операция прервана. Сохранённые ключи не удалены. Проверьте состояние перед повторением.")
        sys.exit(1)
    except Exception:
        print("Не удалось завершить операцию. Проверьте сеть и сохранённый файл восстановления; не повторяйте отправку вслепую.")
        sys.exit(1)
