# liquid-specs

Test zliquid against [Shopify's liquid-spec](https://github.com/Shopify/liquid-spec) test suite.

The Dockerfile pins liquid-spec to commit `84bf25e` (version 2.0.0) and the
reference `liquid` gem to 5.14.1, so results are reproducible. To test against
a newer liquid-spec, override the build args:

```bash
docker build -f liquid-specs/Dockerfile -t zliquid-test \
  --build-arg LIQUID_SPEC_COMMIT=<sha> --build-arg LIQUID_VERSION=<version> .
```

## Quick Start

```bash
# From repo root
zig build
docker build -f liquid-specs/Dockerfile -t zliquid-test .
docker run --rm zliquid-test
```

## Commands

```bash
# Run full liquid-spec suite
docker run --rm zliquid-test

# Run simple test suite (no Docker dependencies issues)
docker run --rm zliquid-test ruby test_zliquid.rb

# Filter tests by pattern
docker run --rm zliquid-test liquid-spec run zliquid_adapter.rb -n "assign"
docker run --rm zliquid-test liquid-spec run zliquid_adapter.rb -n "for"
```

## Files

- `Dockerfile` - Ruby environment with liquid-spec installed
- `zliquid_adapter.rb` - Bridges liquid-spec to zliquid CLI
- `test_zliquid.rb` - Standalone test suite (no gem dependencies)
