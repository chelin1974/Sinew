package com.chelin1974.sinew.config;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Optional;

/**
 * Finds the `.env` file with the server's secrets, so the server can start from the repository
 * root, from backend/ or from backend/target and still use the one file at the root.
 */
public final class DotEnv {

    /** The system property application.yml imports the file from. */
    public static final String PROPERTY = "sinew.env-file";

    private DotEnv() {}

    /**
     * The nearest `.env` at or above {@code start}, looking no higher than the repository root
     * (the folder with `.git`). Outside a repository only {@code start} itself is checked, so an
     * unrelated `.env` further up is never picked up.
     */
    public static Optional<Path> locate(Path start) {
        var from = start.toAbsolutePath().normalize();
        var root = repositoryRoot(from).orElse(from);
        for (var dir = from; dir != null; dir = dir.getParent()) {
            var file = dir.resolve(".env");
            if (Files.isRegularFile(file)) {
                return Optional.of(file);
            }
            if (dir.equals(root)) {
                break;
            }
        }
        return Optional.empty();
    }

    private static Optional<Path> repositoryRoot(Path from) {
        for (var dir = from; dir != null; dir = dir.getParent()) {
            if (Files.exists(dir.resolve(".git"))) {
                return Optional.of(dir);
            }
        }
        return Optional.empty();
    }
}
