# bytebase/dbhub — MCP server for SQL databases, used here for Postgres.
#
# Built from the npm tarball rather than the GitHub tag on purpose: the tarball
# already ships a prebuilt dist/, so this skips the upstream build entirely
# (`pnpm run generate:api-types && tsup && cd frontend && pnpm run build`),
# which would otherwise need openapi codegen and a whole frontend build.
#
# The tarball carries no lockfile, so package-lock.json next to this file is
# vendored. postPatch trims package.json before npm sees it:
#   - devDependencies go: dist/ is prebuilt, so they are never needed, and
#     leaving them in the lock only adds unused packages for scanners to flag.
#   - of the optional database drivers, only pg stays: this repo wires dbhub
#     up for Postgres alone (modules/devenv/mcp-servers.nix). Add a driver
#     here before pointing dbhub at another database.
# Regenerate the lock when bumping version, from the same trim:
#   jq "$TRIM" package/package.json > package.json   # TRIM = the filter below
#   npm install --package-lock-only --ignore-scripts
{
  lib,
  buildNpmPackage,
  fetchzip,
  jq,
}:
buildNpmPackage (finalAttrs: {
  pname = "dbhub";
  version = "2.9.0";

  src = fetchzip {
    url = "https://registry.npmjs.org/@bytebase/dbhub/-/dbhub-${finalAttrs.version}.tgz";
    hash = "sha256-dIAyM7zlDN3xh/NSQ6ioAj3usNczJCwA72ru4ND4q8Q=";
  };

  postPatch = ''
    ${lib.getExe jq} 'del(.devDependencies) | .optionalDependencies |= {pg}' package.json > package.json.new
    mv package.json.new package.json
    cp ${./package-lock.json} package-lock.json
  '';

  npmDepsHash = "sha256-r9d5w7XOmRM5i1Iqm4fuCJ/2G+73hCrdTPlqBaP6kgc=";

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
