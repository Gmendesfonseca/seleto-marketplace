source "https://rubygems.org"

ruby file: ".ruby-version"

gem "rails", "~> 8.1.4", ">= 8.1.4.1"
gem "pg", "~> 1.1"
gem "puma", "8.1.1"
gem "jwt", "3.3.0"

# Transitive dependencies held to releases that are at least 14 days old.
gem "crass", "1.0.8", require: false
gem "json", "3.2.0", require: false
gem "rack", "3.2.8", require: false
gem "websocket-driver", "0.9.0", require: false
gem "websocket-extensions", "0.2.0", require: false

group :development, :test do
  gem "rspec-rails", "8.0.4"
  gem "rubocop-rails-omakase", require: false
  gem "rubocop", "1.92.2", require: false
  gem "rubocop-ast", "1.51.0", require: false
  gem "parser", "3.3.13.0", require: false
end
