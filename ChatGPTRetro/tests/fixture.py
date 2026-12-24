"""Create disposable, locally signed RS256 test tokens with the OpenSSL CLI."""
import base64
import json
import subprocess
import tempfile
import time
from pathlib import Path


def encode(value):
    if not isinstance(value, bytes):
        value = json.dumps(value).encode()
    return base64.urlsafe_b64encode(value).rstrip(b"=").decode()


with tempfile.TemporaryDirectory() as directory:
    key = str(Path(directory) / "key.pem")
    subprocess.run(["openssl", "genrsa", "-out", key, "2048"], check=True)
    modulus = subprocess.check_output(["openssl", "rsa", "-in", key, "-modulus", "-noout"])
    n = bytes.fromhex(modulus.decode().split("=")[1])
    jwk = dict(kty="RSA", kid="test", alg="RS256", n=encode(n), e="AQAB")

    def token(**updates):
        claims = dict(iss="https://auth.openai.com", aud="abc", sub="user",
                      nonce="attempt", exp=int(time.time()) + 300)
        claims.update(updates)
        data = encode(dict(alg="RS256", kid="test")) + "." + encode(claims)
        sig = subprocess.check_output(["openssl", "dgst", "-sha256", "-sign", key],
                                      input=data.encode())
        return data + "." + encode(sig)

    valid = token()
    print(json.dumps(dict(jwks=dict(keys=[jwk]), valid=valid,
                          invalid=[token(exp=1), token(iss="wrong"), token(sub=""),
                                   valid[:-6] + "AAAAAA", "malformed"])))
