"""Run in the Linux lab peer, from a LAN namespace with a fresh browser."""
import sys
from pathlib import Path

from playwright.sync_api import sync_playwright

host, kernel = sys.argv[1:]
if Path("/sys/class/dmi/id/product_name").read_text().strip() != "IsolatedLab-peer":
    sys.exit("Requires the isolated test peer")
if host not in {"10.61.10.1", "10.62.20.1", "192.168.0.1"} or not kernel:
    sys.exit("Expected a fixture gateway and kernel version")

base = f"http://{host}/cgi-bin/luci/"
with sync_playwright() as pw:
    browser = pw.chromium.launch(args=["--disable-background-networking"])
    page = browser.new_page()
    page.set_default_timeout(25000)
    errors = []
    page.on("response", lambda res: errors.append(res.status) if res.status >= 500 else None)
    response = page.goto(base, wait_until="domcontentloaded")
    password = page.locator("[name=luci_password]")
    password.wait_for()
    print("login", response.status, flush=True)
    assert "/luci-static/design/" not in page.content()
    page.locator("[name=luci_username]").fill("root")
    password.fill(Path("/tmp/fixture.pass").read_text().strip())
    password.press("Enter")
    password.wait_for(state="detached")
    assert any(c["name"].startswith("sysauth") and c["value"] for c in page.context.cookies())
    status = page.goto(base + "admin/status/overview", wait_until="domcontentloaded")
    assert status.status == 200 and password.count() == 0
    page.wait_for_function("k => document.body.innerText.includes(k)", arg=kernel)
    assert not errors, errors
    print("overview", status.status, "kernel", kernel, "visible")
    browser.close()
