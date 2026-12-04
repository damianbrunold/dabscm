package scheme.primitives;

import javax.xml.stream.XMLStreamConstants;
import javax.xml.stream.XMLStreamReader;

import scheme.*;

public class PrimitiveXmlAttributes extends Primitive {
    @Override
    public String name() {
        return "xml-attributes";
    }

    @Override
    public String info() {
        return "Syntax: (xml-attributes xml-reader)\n" +
               "Library: (scm xml)\n" +
               "Description: Returns the attributes of the current element as an alist of\n" +
               "  (qualified-name . value) strings: the namespace declarations (xmlns,\n" +
               "  xmlns:p) first, then the other attributes, each in document order. '() if\n" +
               "  the current node is not an element.\n" +
               "Example:\n" +
               "  (xml-attributes reader) => ((\"id\" . \"42\") (\"xml:lang\" . \"en\"))";
    }

    @Override
    public Object apply(SourcePos pos, Object[] arguments) {
        checkArgs(pos, arguments, 1, 1);
        XMLStreamReader reader = (XMLStreamReader) Value.asNativeValue(arguments[0]).value;
        if (reader.getEventType() != XMLStreamConstants.START_ELEMENT) return Value.NIL;
        java.util.ArrayList<Object> items = new java.util.ArrayList<>();
        for (int i = 0; i < reader.getNamespaceCount(); i++) {
            String prefix = reader.getNamespacePrefix(i);
            String name = prefix == null || prefix.isEmpty() ? "xmlns" : "xmlns:" + prefix;
            String uri = reader.getNamespaceURI(i);
            items.add(new Pair(name.toCharArray(), (uri == null ? "" : uri).toCharArray()));
        }
        for (int i = 0; i < reader.getAttributeCount(); i++) {
            String prefix = reader.getAttributePrefix(i);
            String local = reader.getAttributeLocalName(i);
            String name = prefix == null || prefix.isEmpty() ? local : prefix + ":" + local;
            items.add(new Pair(name.toCharArray(), reader.getAttributeValue(i).toCharArray()));
        }
        Object result = Value.NIL;
        for (int i = items.size() - 1; i >= 0; i--) result = new Pair(items.get(i), result);
        return result;
    }
}
