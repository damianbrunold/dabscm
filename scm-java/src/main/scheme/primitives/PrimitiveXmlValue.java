package scheme.primitives;

import javax.xml.stream.XMLStreamReader;
import javax.xml.stream.events.XMLEvent;

import scheme.*;

public class PrimitiveXmlValue extends Primitive {
    @Override
    public String name() {
        return "xml-value";
    }

    @Override
    public String info() {
        return "Syntax: (xml-value xml-reader)\n" +
               "Library: (scm xml)\n" +
               "Description: Reads the text content of the current element (which must contain no child elements) and returns it as a string, \"\" for an empty element; the reader is left on the element's end-element node. On a text node, returns that node's text and leaves the reader where it is, so mixed content (text and child elements) can be read node by node.\n" +
               "Example:\n" +
               "  (xml-value reader) => \"John Doe\"";
    }
    
    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 1, 1);
        XMLStreamReader reader = (XMLStreamReader) Value.asNativeValue(arguments[0]).value;
        try {
            switch (reader.getEventType()) {
                case XMLEvent.CHARACTERS:
                case XMLEvent.SPACE:
                case XMLEvent.CDATA:
                    return reader.getText().toCharArray();
                default:
                    break;
            }
            var val = reader.getElementText();
            if (val == null) return Value.F;
            return val.toCharArray();
        } catch (Exception e) {
            throw new SchemeError(pos, "xml-value failed: ~s", e.getMessage());
        }
    }
}
