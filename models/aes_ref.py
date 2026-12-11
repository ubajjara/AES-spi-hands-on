#!/usr/bin/env python3
"""Modelo de referência do MiniSoC AES (Semana 6).

AES-128 escrito do zero (FIPS-197) mais os modos ECB, CBC e CTR, com a mesma
convenção do RTL:
  * bloco de 128 bits = 16 bytes em ordem de memória; palavra 0 em [127:96];
  * CBC padrão (C0 = E(P0 ^ IV)), com a decifragem encadeada no texto cifrado;
  * CTR do Block Guide: keystream_i = E(IV ^ {64'b0, ctr + i}), contador de
    64 bits que dá a volta (mod 2^64); cifrar e decifrar são a mesma operação.

Uso:
  python3 models/aes_ref.py            # autoteste (FIPS-197) e gera os vetores
  python3 models/aes_ref.py --check    # só o autoteste

Saída: tb/vectors/week6_vectors.mem (hex, uma palavra de 32 bits por linha).
Formato: palavra 0 = número de casos; cada caso =
  mode, decrypt, num_blocks, key0..3, iv0..3, ctr_hi, ctr_lo,
  entrada (4*num_blocks palavras), esperado (4*num_blocks palavras).
"""
import os
import random
import sys

# ---------------------------------------------------------------- AES-128
def _xtime(a):
    a <<= 1
    return (a ^ 0x11B) & 0xFF if a & 0x100 else a

def _gmul(a, b):
    r = 0
    while b:
        if b & 1:
            r ^= a
        a = _xtime(a)
        b >>= 1
    return r

def _make_sbox():
    sbox = [0] * 256
    p = q = 1
    while True:                      # gera as inversas multiplicativas
        p = p ^ ((p << 1) & 0xFF) ^ (0x1B if p & 0x80 else 0)
        q ^= q << 1
        q ^= q << 2
        q ^= q << 4
        q &= 0xFF
        if q & 0x80:
            q ^= 0x09
        x = q ^ ((q << 1) | (q >> 7)) & 0xFF
        x ^= ((q << 2) | (q >> 6)) & 0xFF
        x ^= ((q << 3) | (q >> 5)) & 0xFF
        x ^= ((q << 4) | (q >> 4)) & 0xFF
        sbox[p] = (x ^ 0x63) & 0xFF
        if p == 1:
            break
    sbox[0] = 0x63
    return sbox

SBOX = _make_sbox()
INV_SBOX = [0] * 256
for _i, _v in enumerate(SBOX):
    INV_SBOX[_v] = _i

def expand_key(key):
    """key: 16 bytes -> 11 round keys (listas de 16 bytes)."""
    w = [list(key[4 * i:4 * i + 4]) for i in range(4)]
    rcon = 1
    for i in range(4, 44):
        t = list(w[i - 1])
        if i % 4 == 0:
            t = t[1:] + t[:1]
            t = [SBOX[b] for b in t]
            t[0] ^= rcon
            rcon = _xtime(rcon)
        w.append([a ^ b for a, b in zip(w[i - 4], t)])
    return [sum(w[4 * r:4 * r + 4], []) for r in range(11)]

def _add(s, k):
    return [a ^ b for a, b in zip(s, k)]

def _shift_rows(s):                  # estado em ordem de coluna: s[4*c + r]
    return [s[4 * ((c + r) % 4) + r] for c in range(4) for r in range(4)]

def _inv_shift_rows(s):
    return [s[4 * ((c - r) % 4) + r] for c in range(4) for r in range(4)]

def _mix(s, inv=False):
    m = (14, 11, 13, 9) if inv else (2, 3, 1, 1)
    out = []
    for c in range(4):
        col = s[4 * c:4 * c + 4]
        for r in range(4):
            v = 0
            for k in range(4):
                v ^= _gmul(col[k], m[(k - r) % 4])
            out.append(v)
    return out

def encrypt_block(rks, blk):
    s = _add(list(blk), rks[0])
    for r in range(1, 11):
        s = [SBOX[b] for b in s]
        s = _shift_rows(s)
        if r != 10:
            s = _mix(s)
        s = _add(s, rks[r])
    return bytes(s)

def decrypt_block(rks, blk):
    s = _add(list(blk), rks[10])
    for r in range(9, -1, -1):
        s = _inv_shift_rows(s)
        s = [INV_SBOX[b] for b in s]
        s = _add(s, rks[r])
        if r != 0:
            s = _mix(s, inv=True)
    return bytes(s)

# ---------------------------------------------------------------- modos
ECB, CBC, CTR = 0, 1, 5

def process(mode, decrypt, key, iv, ctr, data):
    """data: bytes (múltiplo de 16). Devolve bytes."""
    rks = expand_key(key)
    out = bytearray()
    v = iv
    for i in range(0, len(data), 16):
        blk = data[i:i + 16]
        if mode == ECB:
            o = decrypt_block(rks, blk) if decrypt else encrypt_block(rks, blk)
        elif mode == CBC:
            if decrypt:
                o = bytes(a ^ b for a, b in zip(decrypt_block(rks, blk), v))
                v = blk
            else:
                o = encrypt_block(rks, bytes(a ^ b for a, b in zip(blk, v)))
                v = o
        elif mode == CTR:
            cin = int.from_bytes(iv, "big") ^ (ctr & (2**64 - 1))
            ks = encrypt_block(rks, cin.to_bytes(16, "big"))
            o = bytes(a ^ b for a, b in zip(blk, ks))
            ctr = (ctr + 1) & (2**64 - 1)
        else:
            raise ValueError("modo não implementado")
        out += o
    return bytes(out)

# ---------------------------------------------------------------- autoteste
def selftest():
    # FIPS-197 Apêndice C.1
    k = bytes.fromhex("000102030405060708090a0b0c0d0e0f")
    pt = bytes.fromhex("00112233445566778899aabbccddeeff")
    ct = bytes.fromhex("69c4e0d86a7b0430d8cdb78070b4c55a")
    rks = expand_key(k)
    assert encrypt_block(rks, pt) == ct, "C.1 cifra"
    assert decrypt_block(rks, ct) == pt, "C.1 decifra"
    assert bytes(rks[10]).hex() == "13111d7fe3944a17f307a78b4d2b30c5", "C.1 K10"
    # Apêndice B
    kb = bytes.fromhex("2b7e151628aed2a6abf7158809cf4f3c")
    ptb = bytes.fromhex("3243f6a8885a308d313198a2e0370734")
    ctb = bytes.fromhex("3925841d02dc09fbdc118597196a0b32")
    assert encrypt_block(expand_key(kb), ptb) == ctb, "B cifra"
    assert decrypt_block(expand_key(kb), ctb) == ptb, "B decifra"
    # Chave A.1 (últimas palavras da expansão)
    assert bytes(expand_key(kb)[10]).hex() == "d014f9a8c9ee2589e13f0cc8b6630ca6", "A.1 K10"
    print("autoteste FIPS-197 (C.1, B, A.1): OK")

    # Contra uma implementação independente, se disponível (só ECB e CBC;
    # o CTR do Block Guide não é o CTR padrão).
    try:
        from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
    except ImportError:
        print("biblioteca 'cryptography' ausente: conferência cruzada ignorada")
        return
    rnd = random.Random(1)
    for _ in range(200):
        key = bytes(rnd.randrange(256) for _ in range(16))
        iv = bytes(rnd.randrange(256) for _ in range(16))
        n = rnd.choice([1, 2, 5, 16])
        data = bytes(rnd.randrange(256) for _ in range(16 * n))
        for mode, mobj in ((ECB, modes.ECB()), (CBC, modes.CBC(iv))):
            c = Cipher(algorithms.AES(key), mobj).encryptor()
            ref = c.update(data) + c.finalize()
            assert process(mode, 0, key, iv, 0, data) == ref, "cruzada cifra"
            d = Cipher(algorithms.AES(key), mobj.__class__(iv) if mode == CBC else modes.ECB()).decryptor()
            assert process(mode, 1, key, iv, 0, ref) == d.update(ref) + d.finalize(), "cruzada decifra"
        # ida e volta no CTR
        ctr = rnd.getrandbits(64)
        e = process(CTR, 0, key, iv, ctr, data)
        assert process(CTR, 1, key, iv, ctr, e) == data, "CTR ida e volta"
    print("conferência cruzada (ECB/CBC, 200 casos) e CTR ida e volta: OK")

# ---------------------------------------------------------------- vetores
def words(b):
    return [int.from_bytes(b[i:i + 4], "big") for i in range(0, len(b), 4)]

def gen(path):
    rnd = random.Random(0x41455336)          # fixa: vetores reproduzíveis
    cases = []
    # caso FIPS-197 C.1 (cifra e decifra, ECB, 1 bloco)
    k = bytes.fromhex("000102030405060708090a0b0c0d0e0f")
    pt = bytes.fromhex("00112233445566778899aabbccddeeff")
    for dec in (0, 1):
        data = bytes.fromhex("69c4e0d86a7b0430d8cdb78070b4c55a") if dec else pt
        cases.append((ECB, dec, 1, k, bytes(16), 0, data))
    for mode in (ECB, CBC, CTR):
        for dec in (0, 1):
            for n in (1, 2, 256):
                key = bytes(rnd.randrange(256) for _ in range(16))
                iv = bytes(rnd.randrange(256) for _ in range(16))
                if mode == CTR:
                    # cruza 32 bits (256 blocos) e dá a volta de 64 bits (2 blocos)
                    ctr = {1: rnd.getrandbits(64), 2: 2**64 - 1, 256: 0xFFFFFFF0}[n]
                else:
                    ctr = 0
                data = bytes(rnd.randrange(256) for _ in range(16 * n))
                cases.append((mode, dec, n, key, iv, ctr, data))
    out = [len(cases)]
    for mode, dec, n, key, iv, ctr, data in cases:
        exp = process(mode, dec, key, iv, ctr, data)
        out += [mode, dec, n] + words(key) + words(iv) + [ctr >> 32, ctr & 0xFFFFFFFF]
        out += words(data) + words(exp)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write("\n".join(f"{w:08x}" for w in out) + "\n")
    print(f"{len(cases)} casos, {len(out)} palavras -> {path}")

if __name__ == "__main__":
    selftest()
    if "--check" not in sys.argv:
        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        gen(os.path.join(root, "tb", "vectors", "week6_vectors.mem"))
