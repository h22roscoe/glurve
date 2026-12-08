# Build a self-contained Erlang release with Gleam, then run it on a slim
# Erlang image. See https://gleam.run/deployment/fly/
ARG GLEAM_VERSION=v1.19.2

FROM ghcr.io/gleam-lang/gleam:${GLEAM_VERSION}-erlang-alpine AS build
WORKDIR /build
# Dependencies first, so they're cached until gleam.toml or manifest.toml change.
COPY gleam.toml manifest.toml ./
RUN gleam deps download
COPY src ./src
COPY priv ./priv
RUN gleam export erlang-shipment

# Must match the OTP major the Gleam image compiles with (29 for v1.19.2),
# because BEAM files from a newer OTP may not load on an older one.
FROM erlang:29-alpine
RUN addgroup -S glurve && adduser -S glurve -G glurve
COPY --from=build --chown=glurve:glurve /build/build/erlang-shipment /app
USER glurve
WORKDIR /app
EXPOSE 1234
ENTRYPOINT ["/app/entrypoint.sh"]
CMD ["run"]
