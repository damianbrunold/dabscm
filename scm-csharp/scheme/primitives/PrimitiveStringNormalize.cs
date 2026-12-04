using System.Text;

namespace scheme;

// %string-normalize ((scm string)): Unicode normalization through String.Normalize.
public class PrimitiveStringNormalize : Primitive
{
    public override string Name() => "%string-normalize";

    public override string Info() =>
        "Syntax: (%string-normalize string form)\n" +
        "Library: (scm string)\n" +
        "Description: Returns string in the Unicode normalization form 'nfc, 'nfd, 'nfkc\n" +
        "  or 'nfkd. Internal: string-normalize-nfc and the others call it.\n" +
        "Example:\n" +
        "  (%string-normalize \"e\\x301;\" 'nfc) => \"\\xe9;\"";

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 2, 2);
        string s = new string(Value.AsString(arguments[0]));
        NormalizationForm form = (Value.IsSymbol(arguments[1]) ? Value.AsSymbol(arguments[1]) : "") switch
        {
            "nfc" => NormalizationForm.FormC,
            "nfd" => NormalizationForm.FormD,
            "nfkc" => NormalizationForm.FormKC,
            "nfkd" => NormalizationForm.FormKD,
            _ => throw new SchemeError(pos, "%string-normalize: expected 'nfc, 'nfd, 'nfkc or 'nfkd"),
        };
        return s.Normalize(form).ToCharArray();
    }
}
