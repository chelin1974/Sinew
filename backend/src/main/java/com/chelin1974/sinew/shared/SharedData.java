package com.chelin1974.sinew.shared;

import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import tools.jackson.databind.JsonNode;

/**
 * Data shared with the iOS app: SinewKit's equipment catalogue and red-flag rules. SinewKit is
 * the source of truth; the build bundles its JSON into `shared/` on the classpath.
 */
public final class SharedData {

    private final Path directory;

    private SharedData(Path directory) {
        this.directory = directory;
    }

    /** The files bundled at build time. */
    public static SharedData bundled() {
        return new SharedData(null);
    }

    /** The files in `directory`, or the bundled ones if it's blank. */
    public static SharedData from(String directory) {
        return directory == null || directory.isBlank() ? bundled() : new SharedData(Path.of(directory));
    }

    public JsonNode read(String name) {
        try (InputStream stream = open(name)) {
            return Json.MAPPER.readTree(stream);
        } catch (IOException e) {
            throw new UncheckedIOException("Couldn't read shared data " + name, e);
        }
    }

    /** IDs from SinewKit's equipment catalogue, in catalogue order. */
    public List<String> equipmentIds() {
        var ids = new ArrayList<String>();
        for (JsonNode item : read("equipment.json").path("equipment")) {
            var id = item.path("id").asString("");
            if (id.isEmpty()) {
                throw new IllegalStateException("equipment.json has an item without an id");
            }
            ids.add(id);
        }
        if (ids.isEmpty() || new HashSet<>(ids).size() != ids.size()) {
            throw new IllegalStateException("equipment.json has no equipment IDs, or repeats one");
        }
        return List.copyOf(ids);
    }

    private InputStream open(String name) throws IOException {
        if (directory != null) {
            return Files.newInputStream(directory.resolve(name));
        }
        var stream = SharedData.class.getClassLoader().getResourceAsStream("shared/" + name);
        if (stream == null) {
            throw new IOException("shared/" + name + " isn't on the classpath");
        }
        return stream;
    }
}
