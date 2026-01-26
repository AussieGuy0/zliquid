FROM ruby:3.3

WORKDIR /app

# Install liquid-spec
RUN gem install specific_install && \
    gem specific_install https://github.com/Shopify/liquid-spec && \
    gem install liquid

# Copy pre-built binary and adapter (build from repo root)
COPY zig-out/bin/zig /app/zig-out/bin/zig
COPY liquid-specs/zliquid_adapter.rb /app/
COPY liquid-specs/test_zliquid.rb /app/

CMD ["liquid-spec", "run", "zliquid_adapter.rb"]
