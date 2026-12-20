#!/usr/bin/env python3
"""Run from Terminal on the development Mac. No tokens in arguments or logs."""
import argparse
import getpass
import hmac
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import uuid

BUNDLE = "com.exrector.MuseGadgetLegacy"
ROOT = Path(__file__).resolve().parent
TOOL = ROOT / "build" / "PalPhonePair"


def main():
    parser = argparse.ArgumentParser(description="Pal Again · один iPhone и Mac")
    parser.add_argument("mode", choices=["check", "pair"])
    parser.add_argument("device", help="UDID или имя iPhone в Xcode")
    parser.add_argument("--keychain", action="store_true", help="использовать SDK-токен Pal Mac")
    args = parser.parse_args()
    if not TOOL.is_file():
        subprocess.run(["bash", str(ROOT / "build.sh")], check=True)
    os.umask(0o077)
    session = str(uuid.uuid4()).upper()
    target = ["--device", args.device, "--timeout", "25"]
    domain = ["--domain-type", "appDataContainer", "--domain-identifier", BUNDLE]
    prefix = "Library/Caches/PalPair-" + session

    def device(*options):
        return subprocess.run(["xcrun", "devicectl", "device", *options],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0

    def launch(phase):
        return device("process", "launch", *target, "--terminate-existing",
                      BUNDLE, "--pal-phone-pair", phase, session)

    def fetch(ext, dst):
        for _ in range(5):
            time.sleep(1)
            if device("copy", "from", *target, *domain, "--source", prefix + ext,
                      "--destination", str(dst)) and dst.is_file():
                return True
        return False

    with tempfile.TemporaryDirectory(prefix="PalPhonePair-") as tmp:
        path = Path(tmp)
        print("Проверяю Pal Again на выбранном iPhone…", flush=True)
        if not launch("prepare") or not fetch(".request", path / "ticket"):
            sys.exit("Нет запроса. Проверьте подключение, разблокировку, Debug-сборку и SDK-токен. "
                     "Уже привязанный гаджет не перезаписывается.")
        if args.keychain:
            token = subprocess.check_output(["security", "find-generic-password", "-s", BUNDLE,
                                             "-a", "sdk-token", "-w"]).strip()
        else:
            if not sys.stdin.isatty():
                sys.exit("Используйте Terminal или --keychain.")
            token = getpass.getpass("SDK-токен этого iPhone: ").strip().encode()
        subprocess.run([str(TOOL), args.mode, session, tmp], input=token + b"\n", check=True)
        del token
        if args.mode == "check":
            print("Проверка завершена. Bluetooth не включался, привязка не создавалась.")
            return
        expected = (path / "expected").read_bytes()
        for attempt in range(3):
            if attempt:
                print("Жду восстановления связи с iPhone…", flush=True)
                time.sleep(3)
            receipt = path / "receipt"
            if not receipt.exists():
                if device("copy", "to", *target, *domain, "--source", str(path / "result.sealed"),
                          "--destination", prefix + ".sealed"):
                    launch("finish")
                fetch(".receipt", receipt)
            if receipt.is_file() and hmac.compare_digest(expected, receipt.read_bytes()):
                print("iPhone подтвердил запись в Keychain. Проверьте статус Online в Pal Again.")
                return
        sys.exit("Нет подтверждения от iPhone. Проверьте Pal Again перед новым сопряжением.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, subprocess.CalledProcessError, KeyboardInterrupt):
        sys.exit("Операция прервана. Действующие привязки не удалялись.")
