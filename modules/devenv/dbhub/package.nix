# bytebase/dbhub — MCP server for SQL databases, used here for Postgres.
#
# Built from the npm tarball rather than the GitHub tag on purpose: the tarball
# already ships a prebuilt dist/, so this skips the upstream build entirely
# (`pnpm run generate:api-types && tsup && cd frontend && pnpm run build`),
# which would otherwise need openapi codegen and a whole frontend build.
#
# The tarball carries no lockfile, so package-lock.json next to this file is
# vendored — generated with `npm install --package-lock-only` against the
# tarball's package.json. Regenerate it when bumping version.
{
  lib,
  buildNpmPackage,
  fetchzip,
}:
buildNpmPackage (finalAttrs: {
  pname = "dbhub";
  version = "0.24.0";

  src = fetchzip {
    url = "https://registry.npmjs.org/@bytebase/dbhub/-/dbhub-${finalAttrs.version}.tgz";
    hash = "sha256-a51aieuW9xOeDK25NILUsuCxf2jeMsyvK5xi+NlkjhQ=";
  };

  postPatch = ''
    cp ${./package-lock.json} package-lock.json
  '';

  npmDepsHash = "sha256-Vl4whwddP8+68wWsQt7SfinUzYOXub2V1JiYYDVeJy8=";

  # dist/ is already built in the tarball.
  dontNpmBuild = true;

  meta = {
    description = "MCP server for SQL databases";
    homepage = "https://github.com/bytebase/dbhub";
    license = lib.licenses.mit;
    mainProgram = "dbhub";
    platforms = lib.platforms.all;
  };
})
