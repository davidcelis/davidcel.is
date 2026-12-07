# syntax=docker/dockerfile:1
ARG RUBY_VERSION=4.0.10
ARG BUNDLER_VERSION=4.1.0

# ---- base: runtime packages shared by every stage ----
FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base
WORKDIR /rails

# libvips + libheif for image processing (see Aptfile), libpq for Postgres
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean && \
    apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libjemalloc2 libvips libheif1 libpq5 postgresql-client && \
    ln -s /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so

ENV BUNDLE_PATH=/usr/local/bundle \
    LD_PRELOAD=/usr/local/lib/libjemalloc.so

# ---- build: compiler toolchain + gems ----
FROM base AS build
ARG BUNDLER_VERSION

RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git pkg-config libpq-dev libvips-dev libheif-dev libyaml-dev

RUN gem install bundler -v $BUNDLER_VERSION --conservative

COPY Gemfile Gemfile.lock .ruby-version ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git

# ---- development: used by .devcontainer ----
FROM build AS development
ENV RAILS_ENV=development

RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    apt-get update -qq && \
    apt-get install --no-install-recommends -y openssh-client sudo less vim

# Non-root user (the devcontainer picks this up as remoteUser)
RUN useradd -m -s /bin/bash -u 1000 rails && \
    echo "rails ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/rails && \
    chown -R rails:rails /rails /usr/local/bundle
USER rails

CMD ["sleep", "infinity"]

# ---- production: default target ----
FROM base AS production
ENV RAILS_ENV=production \
    BUNDLE_DEPLOYMENT=1 \
    BUNDLE_WITHOUT="development:test"

COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY . .

RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    mkdir -p log tmp storage && \
    chown -R rails:rails log tmp storage
USER rails

# Precompile assets (Tailwind + Propshaft); a dummy key avoids needing real credentials
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile

EXPOSE 3000
CMD ["bundle", "exec", "puma", "-C", "config/puma.rb"]
