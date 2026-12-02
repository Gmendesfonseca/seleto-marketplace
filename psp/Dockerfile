ARG RUBY_VERSION=4.0.9
FROM ruby:${RUBY_VERSION}-slim AS build
WORKDIR /psp
ENV BUNDLE_PATH=/usr/local/bundle LANG=C.UTF-8
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential && \
    rm -rf /var/lib/apt/lists/*
COPY Gemfile Gemfile.lock ./
RUN bundle install

FROM ruby:${RUBY_VERSION}-slim
WORKDIR /psp
ENV BUNDLE_PATH=/usr/local/bundle LANG=C.UTF-8
RUN groupadd --system --gid 1000 psp && \
    useradd --system --uid 1000 --gid psp --create-home --shell /usr/sbin/nologin psp
COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --chown=psp:psp . .
USER psp
EXPOSE 4000
HEALTHCHECK --interval=5s --timeout=3s --start-period=10s \
  CMD ruby -rnet/http -e 'exit(Net::HTTP.get_response(URI("http://127.0.0.1:4000/health")).is_a?(Net::HTTPOK) ? 0 : 1)'
CMD ["bundle", "exec", "puma", "-b", "tcp://0.0.0.0:4000", "config.ru"]
