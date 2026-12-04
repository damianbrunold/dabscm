using System.Xml;

namespace scheme;

public class PrimitiveXmlValue : Primitive
{
    public override string Name()
    {
        return "xml-value";
    }

    public override string Info()
    {
        return
            "Syntax: (xml-value xml-reader)\n" +
            "Library: (scm xml)\n" +
            "Description: Reads the text content of the current element (which must contain no child elements) and returns it as a string, \"\" for an empty element; the reader is left on the element's end-element node. On a text node, returns that node's text and leaves the reader where it is, so mixed content (text and child elements) can be read node by node.\n" +
            "Example:\n" +
            "  (xml-value reader) => \"John Doe\"";
    }
    
    public override object Apply(SourcePos? pos, object[] arguments)
    {
        CheckArgs(pos, arguments, 1, 1);
        try
        {
            var pull = (XmlPull) Value.AsNativeValue(arguments[0]).value;
            if (pull.Current == XmlPull.Kind.Text) return pull.CurrentText.ToCharArray();
            return pull.ElementText().ToCharArray();
        }
        catch (Exception e)
        {
            throw new SchemeError(pos, "xml-value failed: ~s", e.Message);
        }
    }
}
