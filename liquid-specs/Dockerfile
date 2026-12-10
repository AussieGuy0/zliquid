FROM ruby:3.3

WORKDIR /app

# Pinned so results are reproducible. To update, change both and check
# liquid-spec's gemspec for the liquid version it needs.
ARG LIQUID_SPEC_COMMIT=84bf25e0edbca5f7e530574788b0f875ab331f50
ARG LIQUID_VERSION=5.14.1

# Install liquid-spec
RUN gem install liquid -v "$LIQUID_VERSION" && \
    git clone https://github.com/Shopify/liquid-spec /tmp/liquid-spec && \
    cd /tmp/liquid-spec && \
    git checkout "$LIQUID_SPEC_COMMIT" && \
    gem build liquid-spec.gemspec && \
    gem install ./liquid-spec-*.gem && \
    rm -rf /tmp/liquid-spec

# Copy pre-built binary and adapter (build from repo root)
COPY zig-out/bin/zig /app/zig-out/bin/zig
COPY liquid-specs/zliquid_adapter.rb /app/
COPY liquid-specs/test_zliquid.rb /app/

CMD ["liquid-spec", "run", "zliquid_adapter.rb"]
