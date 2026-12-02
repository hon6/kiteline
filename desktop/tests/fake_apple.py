"""测试用：一条「像苹果」的证书链（根 → 中间带 WWDR 标记 → 叶子带 App Store 签名标记），签 StoreKit 2 那样的交易 JWS。
本地测试的推送网关用 TARS_APPLE_ROOT_FILE 指向这里写出的根证书（relay/push/proapple.go），正式服务器只认苹果根证书。

  python3 fake_apple.py <目录> init                      写出 root.pem、chain.json（私钥只放这个临时目录）
  python3 fake_apple.py <目录> sign [到期天数] [商品]      打印一个交易 JWS（默认 30 天、月付）
"""
import base64
import datetime
import json
import os
import sys
import time

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
from cryptography.x509.oid import NameOID

LEAF = x509.ObjectIdentifier("1.2.840.113635.100.6.11.1")
INTER = x509.ObjectIdentifier("1.2.840.113635.100.6.2.1")


def _cert(name, key, issuer_name, issuer_key, ca, ext=None):
    now = datetime.datetime.now(datetime.timezone.utc)
    b = (x509.CertificateBuilder().subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, name)]))
         .issuer_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, issuer_name)]))
         .public_key(key.public_key()).serial_number(x509.random_serial_number())
         .not_valid_before(now - datetime.timedelta(hours=1)).not_valid_after(now + datetime.timedelta(days=30))
         .add_extension(x509.BasicConstraints(ca=ca, path_length=None), critical=True))
    if ca:
        b = b.add_extension(x509.KeyUsage(False, False, False, False, False, True, True, False, False), critical=True)
    if ext:
        b = b.add_extension(x509.UnrecognizedExtension(ext, b"\x05\x00"), critical=False)
    return b.sign(issuer_key, hashes.SHA256())


def init(folder):
    rk, ik, lk = (ec.generate_private_key(ec.SECP256R1()) for _ in range(3))
    root = _cert("测试根", rk, "测试根", rk, True)
    inter = _cert("测试中间", ik, "测试根", rk, True, INTER)
    leaf = _cert("测试叶子", lk, "测试中间", ik, False, LEAF)
    with open(os.path.join(folder, "root.pem"), "wb") as fh:
        fh.write(root.public_bytes(serialization.Encoding.PEM))
    chain = {"x5c": [base64.b64encode(c.public_bytes(serialization.Encoding.DER)).decode() for c in (leaf, inter)],
             "key": lk.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()).decode()}
    with open(os.path.join(folder, "chain.json"), "w") as fh:
        json.dump(chain, fh)


def sign(folder, days=30, product="com.mrhong.tars.pro.monthly", original="2000000777"):
    chain = json.load(open(os.path.join(folder, "chain.json")))
    key = serialization.load_pem_private_key(chain["key"].encode(), None)
    b64 = lambda raw: base64.urlsafe_b64encode(raw).decode().rstrip("=")
    head = b64(json.dumps({"alg": "ES256", "x5c": chain["x5c"]}).encode())
    body = b64(json.dumps({"bundleId": "com.mrhong.tars.ios", "productId": product, "originalTransactionId": original,
                           "expiresDate": int((time.time() + float(days) * 86400) * 1000)}).encode())
    r, s = decode_dss_signature(key.sign((head + "." + body).encode(), ec.ECDSA(hashes.SHA256())))
    return head + "." + body + "." + b64(r.to_bytes(32, "big") + s.to_bytes(32, "big"))


if __name__ == "__main__":
    if sys.argv[2] == "init":
        init(sys.argv[1])
    else:
        print(sign(sys.argv[1], *(sys.argv[3:5])))
