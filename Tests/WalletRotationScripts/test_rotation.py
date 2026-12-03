"""Offline tests: synthetic keys, no RPC calls or transaction submission."""
import base64
import hashlib
import importlib.util
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("rotation", ROOT / "tools/wallet/rotate_wallet_tg_ready.py")
rotation = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rotation)


class RotationTests(unittest.TestCase):
    def setUp(self):
        self.anchor = rotation.SigningKey(bytes(range(32)))
        self.current = rotation.SigningKey(bytes([42]) * 32)
        self.new = rotation.SigningKey(bytes([43]) * 32)

    def test_reference_anchor_address_and_trampoline(self):
        # Independent reference vector in gettele/money private_key.rs.
        anchor = rotation.seed_from_hex("b477ef5ed17fb8a2b8faddd7a9835a227243a82c70b190c7af4896155aa7df9f")
        expected = rotation.Address("UQD4d2pzr-W4jzh1wOd52HrsH7rRagzkSUPC3_jCgMxmKz_L")
        self.assertEqual(rotation.anchor_address(anchor), f"0:{expected.hash_part.hex()}")
        code = rotation.Cell.one_from_boc(base64.b64decode(rotation.CODE_BOC))
        self.assertEqual(code.bytes_hash().hex(), rotation.CODE_HASH)

    def test_seed_and_keypair_validation(self):
        seed = self.anchor.encode()
        keypair = seed + self.anchor.verify_key.encode()
        self.assertEqual(rotation.seed_from_hex("0X" + keypair.hex().upper()).encode(), seed)
        for value in ("", "aa", "g" * 64, (seed + bytes(32)).hex(), "aa " * 32):
            with self.assertRaises(ValueError):
                rotation.seed_from_hex(value)

    def test_restore_pair_keeps_address_after_two_rotations(self):
        for signing in (self.current, self.new):
            value = self.anchor.encode().hex() + " " + signing.encode().hex()
            anchor, actual = rotation.parse_secret(value)
            self.assertEqual(rotation.anchor_address(anchor), rotation.anchor_address(self.anchor))
            self.assertEqual(actual.verify_key, signing.verify_key)
            self.assertNotEqual(rotation.anchor_address(actual), rotation.anchor_address(anchor))
        with self.assertRaises(ValueError):
            rotation.parse_secret(self.anchor.encode().hex() + " extra extra")

    def test_message_signatures_address_proof_and_old_key_recovery(self):
        address = rotation.anchor_address(self.anchor)
        with patch.object(rotation.requests.Session, "post", side_effect=AssertionError("network forbidden")):
            boc = rotation.build_rotation(address, self.current, self.new, 17, 2_000_000_000)
        message = rotation.Cell.one_from_boc(base64.b64decode(boc)).begin_parse()
        self.assertEqual(message.read_uint(2), 2)  # ext_in
        self.assertIsNone(message.read_msg_addr())
        destination = message.read_msg_addr()
        self.assertEqual(destination.hash_part, rotation.Address(address).hash_part)
        self.assertEqual(message.read_coins(), 0)
        self.assertEqual(message.read_bit(), 0)  # no replacement StateInit
        self.assertEqual(message.read_bit(), 1)  # body ref
        signed = message.read_ref().begin_parse()
        message.end_parse()
        signature = signed.read_bytes(64)
        unsigned = rotation.Cell()
        for bit in signed.bits:
            unsigned.bits.write_bit(bit)
        unsigned.refs = list(signed.refs)
        self.current.verify_key.verify(unsigned.bytes_hash(), signature)
        self.assertEqual(signed.read_uint(32), 0xFBBA99C8)
        self.assertEqual(signed.read_uint(32), rotation.SUBWALLET_ID)
        self.assertEqual(signed.read_uint(32), 2_000_000_000)
        self.assertEqual(signed.read_uint(32), 17)
        self.assertEqual(signed.read_bytes(32), self.new.verify_key.encode())
        proof_signature = signed.read_ref().begin_parse().read_bytes(64)
        encrypted = signed.read_ref().begin_parse().read_bytes(32)
        signed.end_parse()
        proof = rotation.Cell()
        proof.bits.write_bytes(b"KEY_ROTATION")  # uint96 domain separator
        proof.bits.write_int(0, 8)
        proof.bits.write_bytes(destination.hash_part)
        self.new.verify_key.verify(proof.bytes_hash(), proof_signature)
        mask = hashlib.sha256(self.new.encode() + b"keyChangeSaltV1").digest()
        self.assertEqual(bytes(a ^ b for a, b in zip(mask, encrypted)), self.current.encode())
        self.assertNotEqual(encrypted, bytes(32))

    def test_backup_is_exclusive_private_and_round_trips(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "recovery.json"
            record = {"recovery_keys": self.anchor.encode().hex() + " " + self.new.encode().hex()}
            rotation.save_exclusive(path, record)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertEqual(rotation.load_private(path), record)
            with self.assertRaises(FileExistsError):
                rotation.save_exclusive(path, {"replacement": True})
            os.chmod(path, 0o644)
            with self.assertRaises(ValueError):
                rotation.load_private(path)
            link = Path(directory) / "link"
            link.symlink_to(path)
            with self.assertRaises(OSError):
                rotation.load_private(link)

    def test_rpc_errors_do_not_echo_server_secrets(self):
        rpc = rotation.Rpc()
        with patch.object(rotation.time, "sleep"), patch.object(rpc.session, "post") as post:
            post.return_value.status_code = 200
            post.return_value.json.return_value = {"ok": False, "error": "PRIVATE_MATERIAL"}
            with self.assertRaises(RuntimeError) as error:
                rpc.call("sendBocReturnHash", {"boc": "SIGNED_MATERIAL"})
            self.assertNotIn("PRIVATE_MATERIAL", str(error.exception))
            self.assertNotIn("SIGNED_MATERIAL", str(error.exception))

    def test_invalid_or_unchanged_rotation_rejected(self):
        address = rotation.anchor_address(self.anchor)
        for current, new, seqno, expiry in (
            (self.current, self.current, 1, 100),
            (self.current, self.new, -1, 100),
            (self.current, self.new, 1, 2**32),
        ):
            with self.assertRaises(ValueError):
                rotation.build_rotation(address, current, new, seqno, expiry)


if __name__ == "__main__":
    unittest.main()
