using System;
using System.Security.Cryptography;

namespace scheme;

// rsa-sign, rsa-verify, ecdsa-generate-keypair, ecdsa-sign and ecdsa-verify
// ((scm crypto)): signatures as JWS uses them. Keys are DER bytevectors
// (SubjectPublicKeyInfo, PKCS#8). RSA: 'rs256..'rs512 (PKCS#1 v1.5),
// 'ps256..'ps512 (PSS; .NET's salt is as long as the hash). ECDSA: P-256
// with SHA-256, P-384 with SHA-384, signatures as r || s (IEEE P1363,
// .NET's default).
public class PrimitiveSignature : Primitive
{
    private readonly string name;

    public PrimitiveSignature(string name)
    {
        this.name = name;
    }

    public override string Name() => name;

    public override string Info() => name switch
    {
        "rsa-sign" =>
            "Syntax: (rsa-sign private-key data [algorithm])\n" +
            "Library: (scm crypto)\n" +
            "Description: Signs the bytevector data with an RSA private key (PKCS#8 DER, as\n" +
            "  rsa-generate-keypair returns it) and returns the signature, a bytevector as\n" +
            "  long as the key's modulus. algorithm is 'rs256 (default), 'rs384 or 'rs512\n" +
            "  (PKCS#1 v1.5 with SHA-256, -384, -512), or 'ps256, 'ps384 or 'ps512 (PSS).\n" +
            "Example:\n" +
            "  (define keys (rsa-generate-keypair 2048))\n" +
            "  (define sig (rsa-sign (cadr keys) (string->utf8 \"hello\")))\n" +
            "  (rsa-verify (car keys) (string->utf8 \"hello\") sig) => #t",
        "rsa-verify" =>
            "Syntax: (rsa-verify public-key data signature [algorithm])\n" +
            "Library: (scm crypto)\n" +
            "Description: Returns #t if signature is the signature of data by the private\n" +
            "  key of public-key (SubjectPublicKeyInfo DER), with algorithm as for\n" +
            "  rsa-sign (default 'rs256), else #f. A key that cannot be read is an error.\n" +
            "Example:\n" +
            "  (rsa-verify (car keys) (string->utf8 \"hello\") sig) => #t",
        "ecdsa-generate-keypair" =>
            "Syntax: (ecdsa-generate-keypair [curve])\n" +
            "Library: (scm crypto)\n" +
            "Description: Generates an ECDSA key pair on curve 'p256 (default) or 'p384 and\n" +
            "  returns (public-key private-key): bytevectors in SubjectPublicKeyInfo and\n" +
            "  PKCS#8 DER.\n" +
            "Example:\n" +
            "  (define keys (ecdsa-generate-keypair))",
        "ecdsa-sign" =>
            "Syntax: (ecdsa-sign private-key data)\n" +
            "Library: (scm crypto)\n" +
            "Description: Signs the bytevector data with an ECDSA private key (PKCS#8 DER):\n" +
            "  SHA-256 on P-256, SHA-384 on P-384. Returns r || s, a bytevector of 64 or\n" +
            "  96 bytes (as JWS uses it).\n" +
            "Example:\n" +
            "  (bytevector-length (ecdsa-sign (cadr keys) (string->utf8 \"hello\"))) => 64",
        _ =>
            "Syntax: (ecdsa-verify public-key data signature)\n" +
            "Library: (scm crypto)\n" +
            "Description: Returns #t if signature (r || s) is the signature of data by the\n" +
            "  private key of public-key (SubjectPublicKeyInfo DER), else #f. A key that\n" +
            "  cannot be read is an error.\n" +
            "Example:\n" +
            "  (ecdsa-verify (car keys) (string->utf8 \"hello\") sig) => #t",
    };

    private static (HashAlgorithmName, RSASignaturePadding) RsaAlgorithm(SourcePos? pos, object[] args, int i)
    {
        string a = "rs256";
        if (args.Length > i)
        {
            if (!Value.IsSymbol(args[i]))
                throw new SchemeError(pos, "rsa: expected 'rs256, 'rs384, 'rs512, 'ps256, 'ps384 or 'ps512");
            a = Value.AsSymbol(args[i]);
        }
        return a switch
        {
            "rs256" => (HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1),
            "rs384" => (HashAlgorithmName.SHA384, RSASignaturePadding.Pkcs1),
            "rs512" => (HashAlgorithmName.SHA512, RSASignaturePadding.Pkcs1),
            "ps256" => (HashAlgorithmName.SHA256, RSASignaturePadding.Pss),
            "ps384" => (HashAlgorithmName.SHA384, RSASignaturePadding.Pss),
            "ps512" => (HashAlgorithmName.SHA512, RSASignaturePadding.Pss),
            _ => throw new SchemeError(pos, "rsa: expected 'rs256, 'rs384, 'rs512, 'ps256, 'ps384 or 'ps512"),
        };
    }

    private static HashAlgorithmName EcHash(ECDsa key) =>
        key.KeySize > 256 ? HashAlgorithmName.SHA384 : HashAlgorithmName.SHA256;

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        switch (name)
        {
            case "rsa-sign":
            {
                CheckArgs(pos, arguments, 2, 3);
                var (hash, padding) = RsaAlgorithm(pos, arguments, 2);
                using var rsa = RSA.Create();
                try { rsa.ImportPkcs8PrivateKey(Value.AsBytevector(arguments[0]), out _); }
                catch (Exception) { throw new SchemeError(pos, "rsa-sign: invalid RSA private key"); }
                try { return rsa.SignData(Value.AsBytevector(arguments[1]), hash, padding); }
                catch (CryptographicException e) { throw new SchemeError(pos, "rsa-sign: " + e.Message); }
            }
            case "rsa-verify":
            {
                CheckArgs(pos, arguments, 3, 4);
                var (hash, padding) = RsaAlgorithm(pos, arguments, 3);
                using var rsa = RSA.Create();
                try { rsa.ImportSubjectPublicKeyInfo(Value.AsBytevector(arguments[0]), out _); }
                catch (Exception) { throw new SchemeError(pos, "rsa-verify: invalid RSA public key"); }
                try
                {
                    return rsa.VerifyData(Value.AsBytevector(arguments[1]), Value.AsBytevector(arguments[2]),
                                          hash, padding) ? Value.T : Value.F;
                }
                catch (CryptographicException) { return Value.F; }
            }
            case "ecdsa-generate-keypair":
            {
                CheckArgs(pos, arguments, 0, 1);
                ECCurve curve = ECCurve.NamedCurves.nistP256;
                if (arguments.Length > 0)
                {
                    string c = Value.IsSymbol(arguments[0]) ? Value.AsSymbol(arguments[0]) : "";
                    if (c == "p384") curve = ECCurve.NamedCurves.nistP384;
                    else if (c != "p256")
                        throw new SchemeError(pos, "ecdsa-generate-keypair: expected 'p256 or 'p384");
                }
                using var ec = ECDsa.Create(curve);
                return Pair.List(ec.ExportSubjectPublicKeyInfo(), ec.ExportPkcs8PrivateKey());
            }
            case "ecdsa-sign":
            {
                CheckArgs(pos, arguments, 2, 2);
                using var ec = ECDsa.Create();
                try { ec.ImportPkcs8PrivateKey(Value.AsBytevector(arguments[0]), out _); }
                catch (Exception) { throw new SchemeError(pos, "ecdsa-sign: invalid EC private key"); }
                return ec.SignData(Value.AsBytevector(arguments[1]), EcHash(ec));
            }
            default:
            {
                CheckArgs(pos, arguments, 3, 3);
                using var ec = ECDsa.Create();
                try { ec.ImportSubjectPublicKeyInfo(Value.AsBytevector(arguments[0]), out _); }
                catch (Exception) { throw new SchemeError(pos, "ecdsa-verify: invalid EC public key"); }
                byte[] sig = Value.AsBytevector(arguments[2]);
                if (sig.Length != (ec.KeySize > 256 ? 96 : 64)) return Value.F;
                try { return ec.VerifyData(Value.AsBytevector(arguments[1]), sig, EcHash(ec)) ? Value.T : Value.F; }
                catch (CryptographicException) { return Value.F; }
            }
        }
    }
}
