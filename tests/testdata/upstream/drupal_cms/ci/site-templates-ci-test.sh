#!/bin/bash

# GitLab CI script to test an extension (module, theme, or recipe) against a
# specific site template.
#
# This does NOT run the extension's PHPUnit tests, because they're designed to run
# in isolation, which proves nothing about the extension's compatibility with a given
# site template. This job is a smoke test: it installs the extension alongside a site
# template, then tries to visit certain pages. It requires that the extension has a
# `composer.json` file of its own,  with the `name` and `type` fields defined.
#
# If you're using the standard GitLab CI configuration, this job is already included.
#
# This job uses a SITE_TEMPLATE variable containing the site template's Composer
# package name. The default SITE_TEMPLATE is 'drupal/drupal_cms_starter' but you
# can specify a different value, for example
#
#   variables:
#     SITE_TEMPLATE: drupal/haven
#
# The default version is '@stable', but you can specify a different value using
#
#   variables:
#     SITE_TEMPLATE_VERSION: '1.x-dev'
#
# @api
# This file is part of Drupal CMS's developer-facing API and may be safely relied on.

# This job only works for extensions that have a `composer.json`. If it doesn't,
# that's an error the maintainer needs to fix.
test -f composer.json

# Move the entire extension into a directory so it can be installed as a package repository.
PACKAGE_DIR=$(mktemp -d)
mv ./* $PACKAGE_DIR

# Spin up a new Drupal project.
composer create-project drupal/recommended-project drupal --no-install
cd drupal || exit

# Add the extension from its path repository, the chosen site template, and Drush.
PACKAGE_NAME=$(composer config name --working-dir=$PACKAGE_DIR)
echo "PACKAGE_NAME=$PACKAGE_NAME" && test -n "$PACKAGE_NAME"
EXTENSION_NAME=$(basename $PACKAGE_NAME) && echo "EXTENSION_NAME=$EXTENSION_NAME"
composer repository add $EXTENSION_NAME path $PACKAGE_DIR

COLOR_COLLAPSE=${COLOR_COLLAPSE:-'\e[0;97;46m'}
COLOR_RESET=${COLOR_RESET:-'\e[0m'}
echo -e "\e[0Ksection_start:$(date +%s):composer_require[collapsed=true]\r\e[0K${COLOR_COLLAPSE}--> Composer require and install (click to expand) <--${COLOR_RESET}"
composer require --no-install "$PACKAGE_NAME:@dev" "$SITE_TEMPLATE:${SITE_TEMPLATE_VERSION:-@stable}" drush/drush

# So that we can discover the installed version, don't unpack anything.
composer remove --no-update drupal/core-recipe-unpack
# Install dependencies.
composer install
echo -e "\e[0K${COLOR_COLLAPSE}-- end of collapsible section --${COLOR_RESET}\e[0Ksection_end:$(date +%s):composer_require\r\e[0K"

# For visibility, echo the version of the site template.
INSTALLED_VERSION=$(composer show $SITE_TEMPLATE --format=json | jq -r '.versions[0]')
echo "SITE_TEMPLATE $SITE_TEMPLATE version $INSTALLED_VERSION"

# Install Drupal with the chosen site template.
composer exec drush -- site:install --db-url=sqlite://localhost/db.sqlite --yes "../recipes/$(basename $SITE_TEMPLATE)"

# Install the extension. How we do that depends on its type.
PACKAGE_TYPE=$(composer config type --working-dir=$PACKAGE_DIR)
test -n "$PACKAGE_TYPE"

if [ "$PACKAGE_TYPE" == "drupal-module" ]; then
  composer exec drush -- pm:enable "$EXTENSION_NAME" --yes
elif [ "$PACKAGE_TYPE" == "drupal-theme" ]; then
  composer exec drush -- theme:install "$EXTENSION_NAME" --yes
elif [ "$PACKAGE_TYPE" == "drupal-recipe" ]; then
  composer exec drush -- recipe ../recipes/"$EXTENSION_NAME"
else
  echo "Unsupported package type: $PACKAGE_TYPE"
exit 1
fi

# Launch PHP's built-in web server and try to visit a few pages.
# @todo Try logging in as well.
composer exec drush -- serve 8888 &
sleep 2
for page in ${PAGES:-"/" "/user/login"}; do
  curl --silent --output /dev/null --location --fail "http://127.0.0.1:8888$page" || (echo "Failed to visit $page" && exit 1)
done
