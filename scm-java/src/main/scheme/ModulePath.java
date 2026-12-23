package scheme;

import java.io.File;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

public class ModulePath {
    public static InputStream findBuiltinLibraryStream(String moduleName, String ext) {
        var resName = "/libraries/" + moduleName.replace(" ", "-") + ext;
        return ModulePath.class.getResourceAsStream(resName);
    }

    // The module's source on the module search path, or else in an installed
    // package. (Built-in libraries come before both, see %load-module.)
    public static ModuleSource findModule(Modules modules, String module) {
        var core = modules.getModuleRequired(null, "scm core");
        var source = findModule(core.resolve(null, "*module-search-path*"), module);
        return source != null ? source : findModule(packageSearchPath(modules, core), module);
    }

    // library.scm computes the default on the first call
    private static Object packageSearchPath(Modules modules, Module core) {
        Object path = core.resolve(null, "*package-search-path*");
        if (path != Value.F) return path;
        var current = modules.getCurrentModule();
        modules.setCurrentModule("scm core");
        try {
            return new Scheme(modules).evalString("(package-search-path)", "{package-search-path}");
        } catch (java.io.IOException e) {
            return Value.NIL;
        } finally {
            modules.setCurrentModule(current.getName());
        }
    }

    private static ModuleSource findModule(Object lst, String module) {
        var moduleFile = module.replace(" ", "-");
        while (lst != Value.NIL) {
            String path = new String(Value.asString(Value.asPair(lst).car));
            if (path.endsWith(".slz")) {
                var source = findModuleInZip(SchemePaths.resolve(path), moduleFile);
                if (source != null) return source;
            } else {
                var modulePath = path + "/" + moduleFile + ".scm";
                // a relative search path entry is relative to the current directory
                if (SchemePaths.file(modulePath).exists())
                    return ModuleSource.fromFile(SchemePaths.resolve(modulePath));
                modulePath = path + "/" + moduleFile + ".sld";
                if (SchemePaths.file(modulePath).exists())
                    return ModuleSource.fromFile(SchemePaths.resolve(modulePath));
            }
            lst = Value.asPair(lst).cdr;
        }
        return null;
    }

    private static ModuleSource findModuleInZip(String zipPath, String moduleFile) {
        if (!new File(zipPath).exists()) return null;
        try (var zip = new ZipFile(zipPath)) {
            for (var ext : new String[] { ".sld", ".scm" }) {
                var entryName = moduleFile + ext;
                ZipEntry entry = zip.getEntry(entryName);
                if (entry != null) {
                    try (var stream = zip.getInputStream(entry)) {
                        var content = new String(stream.readAllBytes(), StandardCharsets.UTF_8);
                        return ModuleSource.fromZip(content, zipPath, entryName);
                    }
                }
            }
        } catch (Exception e) {
            // Invalid zip file — skip this search path entry
        }
        return null;
    }
}
