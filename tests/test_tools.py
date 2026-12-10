"""Unit tests for the Python tools in tools/ (standard library only).

    python -I -B -m unittest discover -s tests

Every test works on a fake stick or a fake config in its own temporary folder, with made-up
serial numbers; nothing else is read or changed.
"""
import base64
import contextlib
import io
import plistlib
import shutil
import sys
import tempfile
import unittest
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
import leak_check  # noqa: E402
import redact_config  # noqa: E402
import stage_stick  # noqa: E402

SERIAL, MLB = "C02FAKESERIAL1", "C02FAKEMLB0123456"
UUID = "12345678-ABCD-4ABC-9ABC-123456789ABC"
ROM = bytes.fromhex("A1B2C3D4E5F6")
MAC = bytes.fromhex("0A1B2C3D4E5F")
ECID = 1234567890123
SETUPS = ("1-fast", "2-graphics", "3-old")
# built from parts, so that this file itself holds no address or key for the leak check to find
ADDRESS = "someone" + "@example.org"
KEY_LINE = "-----BEGIN OPENSSH " + "PRIVATE KEY-----"


def fake_config(ap_ecid: int = 0) -> dict:
    return {
        "Kernel": {"Add": [{"BundlePath": "Lilu.kext", "Enabled": True}]},
        "Misc": {"Security": {"ApECID": ap_ecid, "SecureBootModel": "Disabled"}},
        "PlatformInfo": {
            "Generic": {"SystemProductName": "MacBookPro16,2", "SystemSerialNumber": SERIAL,
                        "MLB": MLB, "SystemUUID": UUID, "ROM": ROM},
            "UseRawUuidEncoding": False,
        },
    }


def quietly(func, *args):
    """Run func and return (its result, what it printed)."""
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        result = func(*args)
    return result, out.getvalue()


def write(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


class TempDirTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()


class VerifyTest(TempDirTest):
    """stage_stick.verify accepts whichever boot setup is live: BOOT-SETUP and speedup.sh switch them."""

    def setUp(self):
        super().setUp()
        for setup in SETUPS:
            for name in stage_stick.LIVE_PATHS:
                write(self.root / "Boot-setups" / setup / name, f"{setup} {name}".encode())
        self.switch("1-fast")
        write(self.root / "speedup.sh", b"echo ok\n")
        stage_stick.write_manifest(self.root)

    def switch(self, setup: str) -> None:
        for name, live in stage_stick.LIVE_PATHS.items():
            write(self.root / live, (self.root / "Boot-setups" / setup / name).read_bytes())

    def test_stick_as_built_passes(self):
        code, out = quietly(stage_stick.verify, self.root)
        self.assertEqual(code, 0, out)
        self.assertIn("live boot setup: 1-fast", out)
        self.assertIn("verified 17/17 files unchanged", out)  # 3 setups x 4 files, 4 live files, speedup.sh

    def test_switched_setup_passes(self):
        self.switch("2-graphics")
        code, out = quietly(stage_stick.verify, self.root)
        self.assertEqual(code, 0, out)
        self.assertIn("live boot setup: 2-graphics", out)
        self.assertNotIn("CHANGED", out)

    def test_live_files_from_two_setups_fail(self):
        self.switch("2-graphics")
        write(self.root / "EFI/OC/config.plist", (self.root / "Boot-setups/1-fast/config.plist").read_bytes())
        code, out = quietly(stage_stick.verify, self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("match no boot setup", out)

    def test_changed_file_fails(self):
        write(self.root / "speedup.sh", b"echo changed\n")
        code, out = quietly(stage_stick.verify, self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("CHANGED speedup.sh", out)

    def test_stick_without_setups_checks_live_files_directly(self):
        shutil.rmtree(self.root / "Boot-setups")
        stage_stick.write_manifest(self.root)
        write(self.root / "EFI/OC/config.plist", b"something else")
        code, out = quietly(stage_stick.verify, self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("CHANGED EFI/OC/config.plist", out)

    def test_malformed_manifest_line_is_reported(self):
        with open(self.root / stage_stick.MANIFEST, "ab") as manifest:
            manifest.write(b"not a manifest line\r\n")
        code, out = quietly(stage_stick.verify, self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("MALFORMED MANIFEST.sha256 line 20", out)  # 2 comment lines, 17 files, then this one

    def test_missing_setup_file_fails(self):
        (self.root / "Boot-setups/3-old/OpenCore.efi").unlink()
        code, out = quietly(stage_stick.verify, self.root)
        self.assertEqual(code, 1, out)
        self.assertIn("MISSING Boot-setups/3-old/OpenCore.efi", out)
        self.assertIn("live boot setup: 1-fast", out)


class RedactTest(TempDirTest):
    def test_identity_replaced_and_everything_else_kept(self):
        original = fake_config(ap_ecid=1234567890123)
        clean = redact_config.redact(original)
        generic = clean["PlatformInfo"]["Generic"]
        self.assertEqual(generic["SystemProductName"], "MacBookPro16,2")
        for key in ("SystemSerialNumber", "MLB", "SystemUUID", "ROM"):
            self.assertNotEqual(generic[key], original["PlatformInfo"]["Generic"][key], key)
        self.assertEqual(len(generic["ROM"]), len(ROM))
        self.assertIs(clean["PlatformInfo"]["UseRawUuidEncoding"], False)
        self.assertEqual(clean["Misc"]["Security"]["ApECID"], 0)
        self.assertEqual(clean["Kernel"], original["Kernel"])
        self.assertEqual(original["PlatformInfo"]["Generic"]["MLB"], MLB, "the input must not change")

    def test_identity_keys_outside_platforminfo_are_replaced_too(self):
        cfg = fake_config()
        device = "PciRoot(0x0)/Pci(0x1C,0x0)/Pci(0x0,0x0)"
        cfg["DeviceProperties"] = {"Add": {device: {"local-mac-address": MAC, "AAPL,slot-name": "Internal"}}}
        cfg["NVRAM"] = {"Add": {"4D1EDE05-38C7-4A6A-9CC6-4BCCA8B38C14": {"MLB": MLB, "system-id": UUID}}}
        found = {key for key, _ in redact_config.identity_values(cfg)}
        self.assertLessEqual({"local-mac-address", "MLB", "system-id"}, found)
        clean = redact_config.redact(cfg)
        self.assertEqual(redact_config.identity_values(clean), [])
        self.assertEqual(clean["DeviceProperties"]["Add"][device]["local-mac-address"], bytes(len(MAC)))
        self.assertEqual(clean["DeviceProperties"]["Add"][device]["AAPL,slot-name"], "Internal")

    def test_written_copies_hold_no_identity(self):
        for setup in SETUPS:
            write(self.root / "stick-update/Boot-setups" / setup / "config.plist", plistlib.dumps(fake_config()))
        written, out = quietly(redact_config.write_all, self.root)
        self.assertEqual(sorted(p.name for p in written), [f"{s}.plist" for s in SETUPS])
        for path in written:
            data = path.read_bytes()
            for secret in (SERIAL.encode(), MLB.encode(), UUID.encode(), base64.b64encode(ROM)):
                self.assertNotIn(secret, data, path.name)
        self.assertNotIn(SERIAL, out)


class LeakCheckTest(TempDirTest):
    def setUp(self):
        super().setUp()
        write(self.root / "stick-update/EFI/OC/config.plist", plistlib.dumps(fake_config()))
        write(self.root / "README.md", b"Nothing private here.\n")

    def check(self, *names):
        return quietly(leak_check.check, self.root, list(names))

    def test_clean_files_pass(self):
        code, out = self.check("README.md")
        self.assertEqual(code, 0, out)

    def test_planted_values_are_found_but_never_printed(self):
        planted = {"serial.md": SERIAL, "rom-hex.txt": ROM.hex().upper(), "rom-mac.txt": ROM.hex(":"),
                   "rom-b64.plist": base64.b64encode(ROM).decode(), "uuid.txt": UUID.lower()}
        for name, text in planted.items():
            write(self.root / name, f"value {text}\n".encode())
        code, out = self.check("README.md", *planted)
        self.assertEqual(code, 1, out)
        for name, text in planted.items():
            self.assertIn(name, out)
            self.assertNotIn(text, out)

    def test_mail_addresses_and_keys_are_found(self):
        write(self.root / "a.txt", f"write to {ADDRESS}\n".encode())
        write(self.root / "b.txt", f"{KEY_LINE}\n".encode())
        code, out = self.check("a.txt", "b.txt")
        self.assertEqual(code, 1, out)
        self.assertIn("a.txt", out)
        self.assertIn("b.txt", out)
        self.assertNotIn(ADDRESS, out)

    def test_files_that_must_stay_out_of_git(self):
        write(self.root / "EFI/OC/config.plist", b"")
        write(self.root / "itlwm.kext/Contents/Info.plist", b"")
        code, out = self.check("EFI/OC/config.plist", "itlwm.kext/Contents/Info.plist")
        self.assertEqual(code, 1, out)
        self.assertIn("EFI/OC/config.plist", out)
        self.assertIn("itlwm.kext/Contents/Info.plist", out)

    def test_without_a_real_config_the_other_checks_still_run(self):
        shutil.rmtree(self.root / "stick-update")
        code, out = self.check("README.md")
        self.assertEqual(code, 0, out)
        self.assertIn("no real config.plist", out)

    def test_no_file_names_is_an_error(self):
        # git failing upstream gives an empty list: that must not pass as "0 problems"
        code, out = self.check()
        self.assertEqual(code, 2, out)
        self.assertIn("no file names", out)

    def test_other_spellings_are_found(self):
        write(self.root / "stick-update/EFI/OC/config.plist", plistlib.dumps(fake_config(ap_ecid=ECID)))
        planted = {
            "utf16.txt": f"serial {SERIAL}\r\n".encode("utf-16-le"),  # what Windows PowerShell's > writes
            "uuid-le.txt": f"{uuid.UUID(UUID).bytes_le.hex()}\n".encode(),
            "ecid.txt": f"{ECID}\n".encode(),
            "ecid-hex.txt": f"0x{ECID:X}\n".encode(),
            "rom-dots.txt": f"{ROM.hex('.')}\n".encode(),
            # the ROM inside longer data, starting 1 and 2 bytes after a 3-byte boundary
            "rom-b64-1.txt": base64.b64encode(b"x" + ROM + b"tail") + b"\n",
            "rom-b64-2.txt": base64.b64encode(b"xy" + ROM + b"tail") + b"\n",
        }
        for name, data in planted.items():
            write(self.root / name, data)
        code, out = self.check(*planted)
        self.assertEqual(code, 1, out)
        for name in planted:
            self.assertIn(f"PRIVATE {name}", out)

    def test_staged_copies_are_read_from_their_own_folder(self):
        write(self.root / "staged/README.md", f"value {SERIAL}\n".encode())  # what the next commit would hold
        code, out = quietly(leak_check.check, self.root, ["README.md"], self.root / "staged")
        self.assertEqual(code, 1, out)
        self.assertIn("PRIVATE README.md", out)

    def test_values_of_this_pc_are_found_but_never_printed(self):
        write(self.root / "notes.md", b"laptop pf2fake9\n")
        write(self.root / "mac.txt", b"wifi 0a-1b-2c-3d-4e-5f\n")
        pc = [("BIOS serial number", "PF2FAKE9"), ("network adapter address", MAC)]
        code, out = quietly(leak_check.check, self.root, ["README.md", "notes.md", "mac.txt"], None, pc)
        self.assertEqual(code, 1, out)
        self.assertIn("PRIVATE notes.md: holds this PC's BIOS serial number", out)
        self.assertIn("PRIVATE mac.txt: holds this PC's network adapter address", out)
        self.assertNotIn("PF2FAKE9", out.upper())

    def test_pc_values_are_cleaned_and_junk_dropped(self):
        text = ("BIOS serial number\tPF2FAKE9\r\n"
                "mainboard serial number\tDefault string\r\n"
                "disk serial number\t0025_3881_FAKE_0001.\r\n"
                "system UUID\tFFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF\r\n"
                "network adapter address\t0A:1B:2C:3D:4E:5F\r\n"
                "computer name\tPC\r\n"
                "something else\tSOMETHING123\r\n"
                "no tab here\r\n")
        self.assertEqual(leak_check.parse_pc_values(text), [
            ("BIOS serial number", "PF2FAKE9"),
            ("disk serial number", "0025_3881_FAKE_0001"),
            ("network adapter address", MAC),
        ])

    @unittest.skipUnless(sys.platform == "win32", "asks Windows for this PC's serial numbers")
    def test_this_pc_values_come_back_unprinted(self):
        values, out = quietly(leak_check.this_pc_values)
        # never put `out` or `values` in a failure message: they can hold this PC's real serial numbers
        self.assertTrue(out == "" or out.startswith("note:"), "this_pc_values printed more than a note")
        self.assertTrue(all(kind in leak_check.PC_KINDS for kind, _ in values), "a value of an unknown kind")


if __name__ == "__main__":
    unittest.main()
