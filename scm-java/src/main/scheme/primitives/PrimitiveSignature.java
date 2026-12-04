package scheme.primitives;

import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.PrivateKey;
import java.security.PublicKey;
import java.security.Signature;
import java.security.interfaces.ECKey;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.MGF1ParameterSpec;
import java.security.spec.PKCS8EncodedKeySpec;
import java.security.spec.PSSParameterSpec;
import java.security.spec.X509EncodedKeySpec;
import scheme.*;

/**
 * rsa-sign, rsa-verify, ecdsa-generate-keypair, ecdsa-sign and ecdsa-verify
 * ((scm crypto)): signatures as JWS uses them. Keys are DER bytevectors
 * (SubjectPublicKeyInfo, PKCS#8), as rsa-generate-keypair returns them.
 * RSA: 'rs256..'rs512 (PKCS#1 v1.5), 'ps256..'ps512 (PSS, MGF1 with the
 * same hash, salt as long as the hash). ECDSA: P-256 with SHA-256, P-384
 * with SHA-384, signatures as r || s.
 */
public class PrimitiveSignature extends Primitive {
    private final String name;

    public PrimitiveSignature(String name) {
        this.name = name;
    }

    @Override
    public String name() { return name; }

    @Override
    public String info() {
        switch (name) {
            case "rsa-sign":
                return "Syntax: (rsa-sign private-key data [algorithm])\n" +
                       "Library: (scm crypto)\n" +
                       "Description: Signs the bytevector data with an RSA private key (PKCS#8 DER, as\n" +
                       "  rsa-generate-keypair returns it) and returns the signature, a bytevector as\n" +
                       "  long as the key's modulus. algorithm is 'rs256 (default), 'rs384 or 'rs512\n" +
                       "  (PKCS#1 v1.5 with SHA-256, -384, -512), or 'ps256, 'ps384 or 'ps512 (PSS).\n" +
                       "Example:\n" +
                       "  (define keys (rsa-generate-keypair 2048))\n" +
                       "  (define sig (rsa-sign (cadr keys) (string->utf8 \"hello\")))\n" +
                       "  (rsa-verify (car keys) (string->utf8 \"hello\") sig) => #t";
            case "rsa-verify":
                return "Syntax: (rsa-verify public-key data signature [algorithm])\n" +
                       "Library: (scm crypto)\n" +
                       "Description: Returns #t if signature is the signature of data by the private\n" +
                       "  key of public-key (SubjectPublicKeyInfo DER), with algorithm as for\n" +
                       "  rsa-sign (default 'rs256), else #f. A key that cannot be read is an error.\n" +
                       "Example:\n" +
                       "  (rsa-verify (car keys) (string->utf8 \"hello\") sig) => #t";
            case "ecdsa-generate-keypair":
                return "Syntax: (ecdsa-generate-keypair [curve])\n" +
                       "Library: (scm crypto)\n" +
                       "Description: Generates an ECDSA key pair on curve 'p256 (default) or 'p384 and\n" +
                       "  returns (public-key private-key): bytevectors in SubjectPublicKeyInfo and\n" +
                       "  PKCS#8 DER.\n" +
                       "Example:\n" +
                       "  (define keys (ecdsa-generate-keypair))";
            case "ecdsa-sign":
                return "Syntax: (ecdsa-sign private-key data)\n" +
                       "Library: (scm crypto)\n" +
                       "Description: Signs the bytevector data with an ECDSA private key (PKCS#8 DER):\n" +
                       "  SHA-256 on P-256, SHA-384 on P-384. Returns r || s, a bytevector of 64 or\n" +
                       "  96 bytes (as JWS uses it).\n" +
                       "Example:\n" +
                       "  (bytevector-length (ecdsa-sign (cadr keys) (string->utf8 \"hello\"))) => 64";
            default:
                return "Syntax: (ecdsa-verify public-key data signature)\n" +
                       "Library: (scm crypto)\n" +
                       "Description: Returns #t if signature (r || s) is the signature of data by the\n" +
                       "  private key of public-key (SubjectPublicKeyInfo DER), else #f. A key that\n" +
                       "  cannot be read is an error.\n" +
                       "Example:\n" +
                       "  (ecdsa-verify (car keys) (string->utf8 \"hello\") sig) => #t";
        }
    }

    private static String[] rsaAlgorithm(SourcePos pos, Object[] args, int i) {
        String a = "rs256";
        if (args.length > i) {
            if (!Value.isSymbol(args[i]))
                throw new SchemeError(pos, "rsa: expected 'rs256, 'rs384, 'rs512, 'ps256, 'ps384 or 'ps512");
            a = Value.asSymbol(args[i]);
        }
        switch (a) {
            case "rs256": return new String[] { "SHA256withRSA", null };
            case "rs384": return new String[] { "SHA384withRSA", null };
            case "rs512": return new String[] { "SHA512withRSA", null };
            case "ps256": return new String[] { "RSASSA-PSS", "SHA-256" };
            case "ps384": return new String[] { "RSASSA-PSS", "SHA-384" };
            case "ps512": return new String[] { "RSASSA-PSS", "SHA-512" };
            default:
                throw new SchemeError(pos, "rsa: expected 'rs256, 'rs384, 'rs512, 'ps256, 'ps384 or 'ps512");
        }
    }

    private static Signature rsaSignature(String[] alg) throws Exception {
        Signature s = Signature.getInstance(alg[0]);
        if (alg[1] != null) {
            int saltLength = alg[1].equals("SHA-256") ? 32 : alg[1].equals("SHA-384") ? 48 : 64;
            s.setParameter(new PSSParameterSpec(alg[1], "MGF1", new MGF1ParameterSpec(alg[1]),
                                                saltLength, 1));
        }
        return s;
    }

    private static String ecAlgorithm(ECKey key) {
        int bits = key.getParams().getCurve().getField().getFieldSize();
        return bits > 256 ? "SHA384withECDSAinP1363Format" : "SHA256withECDSAinP1363Format";
    }

    private static PrivateKey privateKey(SourcePos pos, String type, byte[] der) {
        try {
            return KeyFactory.getInstance(type).generatePrivate(new PKCS8EncodedKeySpec(der));
        } catch (Exception e) {
            throw new SchemeError(pos, name(type) + "-sign: invalid " + type + " private key");
        }
    }

    private static PublicKey publicKey(SourcePos pos, String type, byte[] der) {
        try {
            return KeyFactory.getInstance(type).generatePublic(new X509EncodedKeySpec(der));
        } catch (Exception e) {
            throw new SchemeError(pos, name(type) + "-verify: invalid " + type + " public key");
        }
    }

    private static String name(String type) {
        return type.equals("RSA") ? "rsa" : "ecdsa";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        try {
            switch (name) {
                case "rsa-sign": {
                    checkArgs(pos, arguments, 2, 3);
                    String[] alg = rsaAlgorithm(pos, arguments, 2);
                    PrivateKey key = privateKey(pos, "RSA", Value.asBytevector(arguments[0]));
                    Signature s = rsaSignature(alg);
                    s.initSign(key);
                    s.update(Value.asBytevector(arguments[1]));
                    return s.sign();
                }
                case "rsa-verify": {
                    checkArgs(pos, arguments, 3, 4);
                    String[] alg = rsaAlgorithm(pos, arguments, 3);
                    PublicKey key = publicKey(pos, "RSA", Value.asBytevector(arguments[0]));
                    Signature s = rsaSignature(alg);
                    s.initVerify(key);
                    s.update(Value.asBytevector(arguments[1]));
                    try {
                        return s.verify(Value.asBytevector(arguments[2])) ? Value.T : Value.F;
                    } catch (java.security.SignatureException e) {
                        return Value.F;
                    }
                }
                case "ecdsa-generate-keypair": {
                    checkArgs(pos, arguments, 0, 1);
                    String curve = "secp256r1";
                    if (arguments.length > 0) {
                        String c = Value.isSymbol(arguments[0]) ? Value.asSymbol(arguments[0]) : "";
                        if (c.equals("p384")) curve = "secp384r1";
                        else if (!c.equals("p256"))
                            throw new SchemeError(pos, "ecdsa-generate-keypair: expected 'p256 or 'p384");
                    }
                    KeyPairGenerator g = KeyPairGenerator.getInstance("EC");
                    g.initialize(new ECGenParameterSpec(curve));
                    KeyPair kp = g.generateKeyPair();
                    return Pair.list(kp.getPublic().getEncoded(), kp.getPrivate().getEncoded());
                }
                case "ecdsa-sign": {
                    checkArgs(pos, arguments, 2, 2);
                    PrivateKey key = privateKey(pos, "EC", Value.asBytevector(arguments[0]));
                    Signature s = Signature.getInstance(ecAlgorithm((ECKey) key));
                    s.initSign(key);
                    s.update(Value.asBytevector(arguments[1]));
                    return s.sign();
                }
                default: {
                    checkArgs(pos, arguments, 3, 3);
                    PublicKey key = publicKey(pos, "EC", Value.asBytevector(arguments[0]));
                    Signature s = Signature.getInstance(ecAlgorithm((ECKey) key));
                    s.initVerify(key);
                    s.update(Value.asBytevector(arguments[1]));
                    byte[] sig = Value.asBytevector(arguments[2]);
                    int expected = ((ECKey) key).getParams().getCurve().getField().getFieldSize() > 256 ? 96 : 64;
                    if (sig.length != expected) return Value.F;
                    try {
                        return s.verify(sig) ? Value.T : Value.F;
                    } catch (java.security.SignatureException e) {
                        return Value.F;
                    }
                }
            }
        } catch (SchemeError e) {
            throw e;
        } catch (Exception e) {
            throw new SchemeError(pos, name + ": " + e.getMessage());
        }
    }
}
