namespace scheme;

public class PrimitiveXmlAttributes : Primitive
{
    public override string Name() => "xml-attributes";

    public override string Info() =>
        "Syntax: (xml-attributes xml-reader)\n" +
        "Library: (scm xml)\n" +
        "Description: Returns the attributes of the current element as an alist of\n" +
        "  (qualified-name . value) strings: the namespace declarations (xmlns,\n" +
        "  xmlns:p) first, then the other attributes, each in document order. '() if\n" +
        "  the current node is not an element.\n" +
        "Example:\n" +
        "  (xml-attributes reader) => ((\"id\" . \"42\") (\"xml:lang\" . \"en\"))";

    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 1, 1);
        var x = (XmlPull) Value.AsNativeValue(arguments[0]).value;
        var attrs = x.Attributes();
        object result = Value.NIL;
        for (int i = attrs.Count - 1; i >= 0; i--)
            result = new Pair(new Pair(attrs[i].Item1.ToCharArray(), attrs[i].Item2.ToCharArray()), result);
        return result;
    }
}
