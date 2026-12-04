package scheme.primitives;

import java.text.Normalizer;
import scheme.*;

/** %string-normalize ((scm string)): Unicode normalization through java.text.Normalizer. */
public class PrimitiveStringNormalize extends Primitive {
    @Override
    public String name() { return "%string-normalize"; }

    @Override
    public String info() {
        return "Syntax: (%string-normalize string form)\n" +
               "Library: (scm string)\n" +
               "Description: Returns string in the Unicode normalization form 'nfc, 'nfd, 'nfkc\n" +
               "  or 'nfkd. Internal: string-normalize-nfc and the others call it.\n" +
               "Example:\n" +
               "  (%string-normalize \"e\\x301;\" 'nfc) => \"\\xe9;\"";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 2, 2);
        String s = new String(Value.asString(arguments[0]));
        Normalizer.Form form;
        switch (Value.isSymbol(arguments[1]) ? Value.asSymbol(arguments[1]) : "") {
            case "nfc": form = Normalizer.Form.NFC; break;
            case "nfd": form = Normalizer.Form.NFD; break;
            case "nfkc": form = Normalizer.Form.NFKC; break;
            case "nfkd": form = Normalizer.Form.NFKD; break;
            default: throw new SchemeError(pos, "%string-normalize: expected 'nfc, 'nfd, 'nfkc or 'nfkd");
        }
        return Normalizer.normalize(s, form).toCharArray();
    }
}
