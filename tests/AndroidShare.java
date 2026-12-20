package org.offbydefault.openmarks;

import com.sun.source.util.JavacTask;
import java.io.File;
import java.util.List;
import javax.tools.ToolProvider;

public class AndroidShare {
    public static void main(String[] args) throws Exception {
        var compiler = ToolProvider.getSystemJavaCompiler();
        try (var manager = compiler.getStandardFileManager(null,null,null)) {
            var task = (JavacTask) compiler.getTask(null,manager,d -> {
                if (d.getKind() == javax.tools.Diagnostic.Kind.ERROR) throw new AssertionError(d);
            },List.of("-proc:none"),null,manager.getJavaFileObjects(new File(args[0])));
            task.parse();
        }
        String url = "https://example.test/a?q=2#test";
        if (!url.equals(SharedLink.parse("Title\n" + url))) throw new AssertionError();
        for (String bad : List.of("javascript:x","file:///tmp/x","https://a.test https://b.test",
                "https://user:token@example.test","https:///empty","https://","x".repeat(16385))) {
            try { SharedLink.parse(bad); throw new AssertionError(bad); }
            catch (IllegalArgumentException expected) {}
        }
        System.out.println("PASS Java share parser and Android activity source syntax (no SDK linkage or device run)");
    }
}
