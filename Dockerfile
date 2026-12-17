# Copyright 2026 Google LLC
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# substrate-scope: one static binary with the front end embedded.
FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS build
# The golang image sets GOTOOLCHAIN=local; auto fetches go.mod's Go when a
# cached image is an older patch than go.mod asks for.
ENV GOTOOLCHAIN=auto
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY cmd/ ./cmd/
COPY internal/ ./internal/
COPY web/ ./web/
ARG TARGETOS=linux
ARG TARGETARCH=amd64
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags="-s -w" -o /out/substrate-scope ./cmd/substrate-scope

FROM gcr.io/distroless/static:nonroot
COPY --from=build /out/substrate-scope /substrate-scope
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/substrate-scope"]
