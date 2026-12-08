package com.chelin1974.sinew.web;

import com.chelin1974.sinew.api.PhotosApi;
import com.chelin1974.sinew.api.model.ErrorBody;
import com.chelin1974.sinew.shared.Json;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ReadListener;
import jakarta.servlet.ServletException;
import jakarta.servlet.ServletInputStream;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletRequestWrapper;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.filter.OncePerRequestFilter;

/**
 * Caps request bodies: 128 KB for the coach, about 12 MB for photo reviews. A declared length
 * over the cap is refused straight away; otherwise reading stops as soon as it goes over.
 */
public final class BodySizeLimitFilter extends OncePerRequestFilter {

    public static final long MAX_BODY_BYTES = 128 * 1024;
    /** Three photos in each of two check-ins, base64-encoded, plus room for the rest. */
    public static final long MAX_PHOTO_REVIEW_BODY_BYTES =
            6 * (long) Math.ceil(RequestChecks.MAX_PHOTO_BYTES * 4 / 3.0) + 64 * 1024;

    /** Thrown while reading a body that turns out to be over the cap. */
    public static final class BodyTooLargeException extends IOException {
        private final long limit;

        BodyTooLargeException(long limit) {
            super("Body over " + limit + " bytes");
            this.limit = limit;
        }

        public long limit() {
            return limit;
        }
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        var limit = PhotosApi.PATH_REVIEW_PHOTOS.equals(request.getRequestURI())
                ? MAX_PHOTO_REVIEW_BODY_BYTES : MAX_BODY_BYTES;
        if (request.getContentLengthLong() > limit) {
            write(response, tooLarge(limit));
            return;
        }
        chain.doFilter(new LimitedRequest(request, limit), response);
    }

    static ResponseEntity<ErrorBody> tooLarge(long limit) {
        return ApiExceptionHandler.body(HttpStatus.CONTENT_TOO_LARGE, "too_large",
                "Requests can be up to " + limit + " bytes.");
    }

    /** Writes an error from a filter, before Spring MVC is involved. */
    static void write(HttpServletResponse response, ResponseEntity<ErrorBody> error) throws IOException {
        response.setStatus(error.getStatusCode().value());
        response.setContentType(MediaType.APPLICATION_JSON_VALUE);
        Json.MAPPER.writeValue(response.getOutputStream(), error.getBody());
    }

    private static final class LimitedRequest extends HttpServletRequestWrapper {
        private final long limit;
        private ServletInputStream stream;

        LimitedRequest(HttpServletRequest request, long limit) {
            super(request);
            this.limit = limit;
        }

        @Override
        public ServletInputStream getInputStream() throws IOException {
            if (stream == null) {
                stream = new LimitedStream(super.getInputStream(), limit);
            }
            return stream;
        }
    }

    private static final class LimitedStream extends ServletInputStream {
        private final ServletInputStream source;
        private final long limit;
        private long read;

        LimitedStream(ServletInputStream source, long limit) {
            this.source = source;
            this.limit = limit;
        }

        @Override
        public int read() throws IOException {
            var value = source.read();
            if (value != -1) {
                count(1);
            }
            return value;
        }

        @Override
        public int read(byte[] buffer, int offset, int length) throws IOException {
            var count = source.read(buffer, offset, length);
            if (count > 0) {
                count(count);
            }
            return count;
        }

        private void count(int bytes) throws BodyTooLargeException {
            read += bytes;
            if (read > limit) {
                throw new BodyTooLargeException(limit);
            }
        }

        @Override
        public boolean isFinished() {
            return source.isFinished();
        }

        @Override
        public boolean isReady() {
            return source.isReady();
        }

        @Override
        public void setReadListener(ReadListener listener) {
            source.setReadListener(listener);
        }
    }
}
