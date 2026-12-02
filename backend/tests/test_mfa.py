"""Two-step sign-in with an authenticator app (TOTP), recovery codes, trusted computers, policy, theme."""
import base64
import hashlib
import hmac
import struct
import time

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.security import forget_access


def totp(secret: str, offset: int = 0) -> str:
    key = base64.b32decode(secret)
    step = int(time.time() // 30) + offset
    h = hmac.new(key, struct.pack(">Q", step), hashlib.sha1).digest()
    o = h[19] & 15
    return f"{(struct.unpack('>I', h[o:o + 4])[0] & 0x7FFFFFFF) % 1_000_000:06d}"


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


def login(client, u, p, **extra):
    return client.post("/api/v1/auth/login", json={"username": u, "password": p, **extra})


def auth(r):
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def test_self_setup_verify_trust_and_disable(client):
    h = auth(login(client, "manager1", "manager123"))
    setup = client.post("/api/v1/auth/mfa/setup", headers=h).json()
    assert setup["otpauth_uri"].startswith("otpauth://totp/")
    assert client.post("/api/v1/auth/mfa/confirm", headers=h, json={"code": "000000"}).status_code == 422
    codes = client.post("/api/v1/auth/mfa/confirm", headers=h, json={"code": totp(setup["secret"])}).json()["recovery_codes"]
    assert len(codes) == 8

    # next sign-in needs a code
    r = login(client, "manager1", "manager123").json()
    assert r["mfa_required"] == "VERIFY" and "access_token" not in r
    bad = client.post("/api/v1/auth/login/mfa", json={"challenge": r["challenge"], "code": "123456"})
    assert bad.status_code == 401 and "tries left" in bad.json()["error"]["message"]
    ok = client.post("/api/v1/auth/login/mfa", json={"challenge": r["challenge"], "code": codes[0], "trust_device": True})
    assert ok.status_code == 200 and ok.json()["access_token"] and ok.json()["device_token"]
    # recovery code works once only; trusted computer skips the code
    r2 = login(client, "manager1", "manager123").json()
    assert client.post("/api/v1/auth/login/mfa", json={"challenge": r2["challenge"], "code": codes[0]}).status_code == 401
    trusted = login(client, "manager1", "manager123", device_token=ok.json()["device_token"]).json()
    assert "access_token" in trusted

    # turn it off again (needs a code); an admin reset also works
    h = auth(login(client, "manager1", "manager123", device_token=ok.json()["device_token"]))
    assert client.post("/api/v1/auth/mfa/disable", headers=h, json={"code": codes[1]}).status_code == 204
    assert "access_token" in login(client, "manager1", "manager123").json()


def test_policy_forces_setup_and_admin_reset(client):
    o = auth(login(client, "owner", "owner12345"))
    assert client.put("/api/v1/admin/security/mfa-policy", headers=o, json={"policy": "STAFF"}).status_code == 204
    r = login(client, "cashier1", "cashier123").json()
    assert r["mfa_required"] == "SETUP" and r["secret"]
    done = client.post("/api/v1/auth/login/mfa", json={"challenge": r["challenge"], "code": totp(r["secret"])}).json()
    assert done["access_token"] and len(done["recovery_codes"]) == 8
    h = auth(type("R", (), {"json": lambda self: done})())
    assert client.post("/api/v1/auth/mfa/disable", headers=h, json={"code": done["recovery_codes"][0]}).status_code == 403
    # riders are not covered by STAFF
    assert "access_token" in login(client, "rider1", "rider1234").json()
    # lost phone: owner resets the cashier
    cashier_id = done["user"]["user_id"]
    assert client.post(f"/api/v1/admin/users/{cashier_id}/mfa-reset", headers=o).status_code == 204
    assert login(client, "cashier1", "cashier123").json()["mfa_required"] == "SETUP"
    # back to normal for the other tests
    client.put("/api/v1/admin/security/mfa-policy", headers=o, json={"policy": "OFF"})
    client.post(f"/api/v1/admin/users/{cashier_id}/mfa-reset", headers=o)
    forget_access()


def test_theme(client):
    o = auth(login(client, "owner", "owner12345"))
    m = auth(login(client, "manager1", "manager123"))
    assert client.put("/api/v1/company/theme", headers=m, json={"theme": "aqua"}).status_code == 403
    assert client.put("/api/v1/company/theme", headers=o, json={"theme": "pink"}).status_code == 422
    assert client.put("/api/v1/company/theme", headers=o, json={"theme": "aqua"}).json()["theme"] == "aqua"
    assert client.get("/api/v1/public/company").json()["theme"] == "aqua"
    client.put("/api/v1/company/theme", headers=o, json={"theme": "ocean"})
