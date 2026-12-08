package com.chelin1974.sinew;

import com.chelin1974.sinew.shared.Json;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;
import tools.jackson.databind.JsonNode;
import tools.jackson.dataformat.yaml.YAMLMapper;

/** Files outside this folder that the tests check against: the contract and SinewKit's sources. */
public final class Contract {

    public static final Path ROOT = repositoryRoot();

    private Contract() {
    }

    /** A file in contract/, parsed. */
    public static JsonNode json(String name) {
        return Json.MAPPER.readTree(text(ROOT.resolve("contract").resolve(name)));
    }

    /** A file in contract/, as text. */
    public static String raw(String name) {
        return text(ROOT.resolve("contract").resolve(name));
    }

    /** contract/openapi.yaml, parsed. */
    public static JsonNode openApi() {
        return new YAMLMapper().readTree(raw("openapi.yaml"));
    }

    /** A schema from the spec's components, with any {@code $ref} at the top level followed. */
    public static JsonNode schema(String name) {
        return openApi().path("components").path("schemas").path(name);
    }

    public static String swiftSource(String relative) {
        return text(ROOT.resolve("Packages/SinewKit/Sources/SinewKit").resolve(relative));
    }

    /** The raw case names of a Swift enum declared in `source`. */
    public static List<String> swiftEnumCases(String source, String name) {
        var start = Pattern.compile("\\benum " + name + "\\b").matcher(source);
        if (!start.find()) {
            throw new IllegalArgumentException("enum " + name + " not found");
        }
        var rest = source.substring(start.start());
        var bodyStart = rest.indexOf('{') + 1;
        var end = rest.indexOf('}', bodyStart);
        var publicVar = rest.indexOf("public var", bodyStart);
        if (publicVar != -1 && publicVar < end) {
            end = publicVar;
        }
        var cases = new ArrayList<String>();
        var line = Pattern.compile("^\\s*case\\s+([^\\n]+)$", Pattern.MULTILINE).matcher(rest.substring(bodyStart, end));
        while (line.find()) {
            for (var part : line.group(1).split(",")) {
                var pieces = part.split("=");
                cases.add(pieces.length > 1 ? Json.MAPPER.readValue(pieces[1].strip(), String.class) : pieces[0].strip());
            }
        }
        return cases;
    }

    private static String text(Path path) {
        try {
            return Files.readString(path);
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    /** The nearest folder above the working directory that holds Packages/SinewKit. */
    private static Path repositoryRoot() {
        for (var directory = Path.of("").toAbsolutePath(); directory != null; directory = directory.getParent()) {
            if (Files.isDirectory(directory.resolve("Packages/SinewKit"))) {
                return directory;
            }
        }
        throw new IllegalStateException("Couldn't find Packages/SinewKit above " + Path.of("").toAbsolutePath());
    }
}
