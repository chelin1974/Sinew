package com.chelin1974.sinew.config;

import static org.assertj.core.api.Assertions.assertThat;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

class DotEnvTest {

    @TempDir
    Path home;

    private Path repo() throws IOException {
        var repo = Files.createDirectories(home.resolve("sinew"));
        Files.createDirectories(repo.resolve(".git"));
        Files.createDirectories(repo.resolve("backend/target"));
        return repo;
    }

    @Test
    void findsTheRepositorysFileFromBackendAndTarget() throws IOException {
        var repo = repo();
        var env = Files.writeString(repo.resolve(".env"), "SINEW_API_TOKEN=x\n");

        assertThat(DotEnv.locate(repo)).contains(env);
        assertThat(DotEnv.locate(repo.resolve("backend"))).contains(env);
        assertThat(DotEnv.locate(repo.resolve("backend/target"))).contains(env);
    }

    @Test
    void theNearestFileWins() throws IOException {
        var repo = repo();
        Files.writeString(repo.resolve(".env"), "SINEW_API_TOKEN=root\n");
        var backend = Files.writeString(repo.resolve("backend/.env"), "SINEW_API_TOKEN=backend\n");

        assertThat(DotEnv.locate(repo.resolve("backend/target"))).contains(backend);
    }

    @Test
    void neverLooksAboveTheRepository() throws IOException {
        var repo = repo();
        Files.writeString(home.resolve(".env"), "UNRELATED=1\n");

        assertThat(DotEnv.locate(repo.resolve("backend"))).isEmpty();
    }

    @Test
    void outsideARepositoryOnlyTheWorkingFolderCounts() throws IOException {
        Files.writeString(home.resolve(".env"), "UNRELATED=1\n");
        var deploy = Files.createDirectories(home.resolve("sinew-api"));

        assertThat(DotEnv.locate(deploy)).isEmpty();
        var env = Files.writeString(deploy.resolve(".env"), "SINEW_API_TOKEN=x\n");
        assertThat(DotEnv.locate(deploy)).contains(env);
    }
}
