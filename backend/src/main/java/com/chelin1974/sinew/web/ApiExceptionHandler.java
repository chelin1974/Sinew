package com.chelin1974.sinew.web;

import com.anthropic.errors.AnthropicServiceException;
import com.chelin1974.sinew.api.model.ErrorBody;
import com.chelin1974.sinew.claude.UnusableReplyException;
import com.chelin1974.sinew.shared.EventLog;
import java.util.LinkedHashMap;
import java.util.stream.Collectors;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.web.HttpMediaTypeNotSupportedException;
import org.springframework.web.HttpRequestMethodNotSupportedException;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.method.annotation.HandlerMethodValidationException;
import org.springframework.web.servlet.resource.NoResourceFoundException;
import tools.jackson.core.exc.StreamReadException;
import tools.jackson.databind.DatabindException;

/**
 * Turns every failure into the contract's error body, {@code {"error", "message"}}. Messages
 * name the problem but never echo what was sent: a photo or a message could be in it.
 */
@RestControllerAdvice
public class ApiExceptionHandler {

    private final EventLog log = EventLog.slf4j(ApiExceptionHandler.class);

    @ExceptionHandler(ApiException.class)
    ResponseEntity<ErrorBody> api(ApiException e) {
        if (e.status().is5xxServerError()) {
            logFailure(e.status(), e.code(), e.getCause());
        }
        return body(e.status(), e.code(), e.getMessage());
    }

    @ExceptionHandler(MethodArgumentNotValidException.class)
    ResponseEntity<ErrorBody> invalid(MethodArgumentNotValidException e) {
        var message = e.getBindingResult().getFieldErrors().stream()
                .map(error -> error.getField() + ": " + error.getDefaultMessage())
                .distinct()
                .collect(Collectors.joining("; "));
        return body(HttpStatus.BAD_REQUEST, "invalid_request", message.isEmpty() ? "The request isn't valid." : message);
    }

    @ExceptionHandler(HandlerMethodValidationException.class)
    ResponseEntity<ErrorBody> invalid(HandlerMethodValidationException e) {
        return body(HttpStatus.BAD_REQUEST, "invalid_request", "The request isn't valid.");
    }

    @ExceptionHandler(HttpMessageNotReadableException.class)
    ResponseEntity<ErrorBody> unreadable(HttpMessageNotReadableException e) {
        for (Throwable cause = e; cause != null; cause = cause.getCause()) {
            if (cause instanceof BodySizeLimitFilter.BodyTooLargeException tooLarge) {
                return BodySizeLimitFilter.tooLarge(tooLarge.limit());
            }
            if (cause instanceof StreamReadException) {
                return body(HttpStatus.BAD_REQUEST, "invalid_request", "The body isn't valid JSON.");
            }
            if (cause instanceof DatabindException databind) {
                var path = databind.getPath().stream()
                        .map(reference -> reference.getPropertyName() != null
                                ? reference.getPropertyName() : "[" + reference.getIndex() + "]")
                        .collect(Collectors.joining(".")).replace(".[", "[");
                return body(HttpStatus.BAD_REQUEST, "invalid_request",
                        (path.isEmpty() ? "body" : path) + ": invalid value");
            }
        }
        return body(HttpStatus.BAD_REQUEST, "invalid_request", "The body couldn't be read.");
    }

    @ExceptionHandler(HttpMediaTypeNotSupportedException.class)
    ResponseEntity<ErrorBody> mediaType(HttpMediaTypeNotSupportedException e) {
        return body(HttpStatus.BAD_REQUEST, "invalid_request", "Send the body as JSON.");
    }

    @ExceptionHandler(HttpRequestMethodNotSupportedException.class)
    ResponseEntity<ErrorBody> methodNotAllowed(HttpRequestMethodNotSupportedException e) {
        return body(HttpStatus.METHOD_NOT_ALLOWED, "method_not_allowed", "Method not allowed.");
    }

    @ExceptionHandler(NoResourceFoundException.class)
    ResponseEntity<ErrorBody> notFound(NoResourceFoundException e) {
        return body(HttpStatus.NOT_FOUND, "not_found", "No such endpoint.");
    }

    @ExceptionHandler(Exception.class)
    ResponseEntity<ErrorBody> unexpected(Exception e) {
        logFailure(HttpStatus.INTERNAL_SERVER_ERROR, "internal", e);
        return body(HttpStatus.INTERNAL_SERVER_ERROR, "internal", "Something went wrong.");
    }

    static ResponseEntity<ErrorBody> body(HttpStatus status, String code, String message) {
        return ResponseEntity.status(status).body(new ErrorBody(code, message));
    }

    private void logFailure(HttpStatus status, String code, Throwable error) {
        var fields = new LinkedHashMap<String, Object>();
        fields.put("status", status.value());
        fields.put("code", code);
        fields.put("error", describe(error));
        log.warn("http.error", fields);
    }

    /** What failed, without anything the user sent. */
    private static String describe(Throwable error) {
        return switch (error) {
            case null -> "unknown";
            case AnthropicServiceException service -> service.getClass().getSimpleName() + " " + service.statusCode();
            case UnusableReplyException unusable -> unusable.reason();
            default -> error.getClass().getSimpleName();
        };
    }
}
