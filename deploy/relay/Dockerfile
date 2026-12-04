FROM dart:3.14 AS build
WORKDIR /app
COPY tool/listen_together_relay.dart ./relay.dart
RUN dart compile exe relay.dart -o /app/relay

FROM dart:3.14
COPY --from=build /app/relay /app/relay
ENV RELAY_BIND=0.0.0.0
ENV PORT=8080
USER 65532:65532
EXPOSE 8080
CMD ["/app/relay"]

