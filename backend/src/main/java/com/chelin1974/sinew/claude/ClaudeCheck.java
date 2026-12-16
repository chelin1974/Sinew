package com.chelin1974.sinew.claude;

import com.anthropic.errors.AnthropicException;
import com.anthropic.errors.CredentialResolutionException;
import com.anthropic.errors.NoCredentialsException;
import com.anthropic.errors.NotFoundException;
import com.anthropic.errors.PermissionDeniedException;
import com.anthropic.errors.UnauthorizedException;
import com.chelin1974.sinew.api.model.ConnectionCheck;
import com.chelin1974.sinew.shared.EventLog;
import java.util.Map;

/**
 * Whether the server can use Claude, for the app's connection test. Looks the model up with the
 * Models API, which checks the key and access to the model without using any tokens.
 */
public final class ClaudeCheck {

    /** Looks up a model by ID, throwing the SDK's errors. */
    @FunctionalInterface
    public interface ModelLookup {
        void retrieve(String model);
    }

    private final ModelLookup lookup;
    private final String model;
    private final EventLog log;

    public ClaudeCheck(ModelLookup lookup, String model, EventLog log) {
        this.lookup = lookup;
        this.model = model;
        this.log = log;
    }

    public ConnectionCheck check() {
        var claude = status();
        log.info("connection.check", Map.of("claude", claude.toString()));
        return new ConnectionCheck(claude, model);
    }

    private ConnectionCheck.ClaudeEnum status() {
        try {
            lookup.retrieve(model);
            return ConnectionCheck.ClaudeEnum.OK;
        } catch (NoCredentialsException | CredentialResolutionException e) {
            return ConnectionCheck.ClaudeEnum.NO_KEY;
        } catch (UnauthorizedException | PermissionDeniedException e) {
            return ConnectionCheck.ClaudeEnum.KEY_REJECTED;
        } catch (NotFoundException e) {
            return ConnectionCheck.ClaudeEnum.MODEL_UNAVAILABLE;
        } catch (AnthropicException e) {
            return ConnectionCheck.ClaudeEnum.UNREACHABLE;
        }
    }
}
