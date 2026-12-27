#!/usr/bin/env bash
# Packs, tries and publishes the dotnet new templates. Run by the workflows.
#
#   eng/publish.sh gitea <project.csproj>   needs PACKAGES_TOKEN
#   eng/publish.sh nuget <project.csproj>   needs NUGET_API_KEY
#
# Versions
#   gitea  The next version after the highest release in the feed (or VersionPrefix, if that is higher):
#          main raises the patch (0.1.0 -> 0.1.1) and tags the commit v0.1.1; any other branch is a
#          prerelease of that version, numbered per branch (0.1.1-feature-x.1, then .2).
#          For a new minor or major, raise VersionPrefix: 0.5.0 makes the next release 0.5.1.
#   nuget  The version in the commit's tag, so nuget.org gets the same number as Gitea.
#
# The templates get the versions of the Gears packages already in the same feed: each one's latest release, or
# for a branch build, the latest from its branch of the same name if that is newer. The versions in content/ are
# only for packing by hand. Packing compiles nothing, so a project is created from each template and built
# before anything is published.
set -euo pipefail
shopt -s inherit_errexit   # without it, a failure inside $(...) would not stop the script

# .NET needs ICU, which some runner images leave out.
ldconfig -p 2>/dev/null | grep libicuuc >/dev/null || export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=true

die() { echo "::error::$*" >&2; exit 1; }

target=${1:?usage: publish.sh gitea|nuget project.csproj}
project=${2:?usage: publish.sh gitea|nuget project.csproj}
[ -f "$project" ] || die "$project doesn't exist."
root=$(cd "$(dirname "$0")/.." && pwd)
repo=$(cd "$(dirname "$project")" && git rev-parse --show-toplevel)
id=$(basename "$project" .csproj)
out=$root/artifacts/packages
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

case $target in
  gitea)
    key=${PACKAGES_TOKEN:-}; [ -n "$key" ] || die "The PACKAGES_TOKEN secret isn't set."
    feed="$GITHUB_SERVER_URL/api/packages/$GITHUB_REPOSITORY_OWNER/nuget"
    source="$feed/index.json"; packages="$feed/package"
    [ "$GITHUB_REF_NAME" = main ] && release=true || release=false ;;
  nuget)
    key=${NUGET_API_KEY:-}; [ -n "$key" ] || die "The NUGET_API_KEY secret isn't set."
    source="https://api.nuget.org/v3/index.json"; packages="https://api.nuget.org/v3-flatcontainer"
    release=true ;;
  *) die "Unknown target '$target'." ;;
esac

# Every version of a package in the feed, prereleases included. Anything but "found" or "not found" stops the build,
# so an unreachable feed is never mistaken for an empty one.
versions() {
  local reply status
  reply=$(curl -sS --retry 3 -w '\n%{http_code}' "$packages/${1,,}/index.json")
  status=${reply##*$'\n'}
  case $status in
    200) grep -oE '"[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?"' <<<"$reply" | tr -d '"' || true ;;
    404) ;;
    *) die "Reading $1's versions from $packages failed with HTTP $status." ;;
  esac
}

releases() { grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' || true; }

# The highest version. sort -V alone puts 0.1.1-feature-x.1 after 0.1.1, but it puts 0.1.1~feature-x.1 before it.
highest() { sed 's/-/~/' | sort -V | tail -n 1 | sed 's/~/-/'; }

# The branch as a prerelease label: feature/My_Thing -> feature-my-thing. A label of only digits gets a
# letter, since 007 isn't a valid one.
label=$(tr '[:upper:]' '[:lower:]' <<<"${GITHUB_REF_NAME:-}" | sed -E 's/[^a-z0-9]+/-/g; s/^-+//' \
  | cut -c1-30 | sed -E 's/-+$//; s/^([0-9]*)$/b\1/')

next_version() {
  local published prefix major minor patch next last
  published=$(versions "$id")
  prefix=$(dotnet msbuild "$project" -getProperty:VersionPrefix | tr -d '[:space:]')
  IFS=. read -r major minor patch < <(printf '%s\n' $published "$prefix" | releases | sort -V | tail -n 1)
  next="$major.$minor.$((patch + 1))"
  if $release; then echo "$next"; return; fi
  next+="-$label"
  last=$(sed -nE "s/^$next\.([0-9]+)$/\1/p" <<<"$published" | sort -n | tail -n 1)
  echo "$next.$((${last:-0} + 1))"
}

if [ "$target" = gitea ]; then
  # Gears.* packages come only from Gitea, and everything else only from nuget.org.
  gitea_source="<add key=\"gitea\" value=\"$source\" allowInsecureConnections=\"true\" />"
  gitea_mapping='<packageSource key="gitea"><package pattern="Gears.*" /></packageSource>'
fi
cat > "$work/nuget.config" <<XML
<configuration>
  <packageSources>
    <clear />
    <add key="nuget.org" value="https://api.nuget.org/v3/index.json" />
    ${gitea_source:-}
  </packageSources>
  <packageSourceMapping>
    <clear />
    <packageSource key="nuget.org"><package pattern="*" /></packageSource>
    ${gitea_mapping:-}
  </packageSourceMapping>
</configuration>
XML
# NuGet remembers a feed's versions for 30 minutes, which would hide one that was just published.
restore=("-p:RestoreConfigFile=$work/nuget.config" -p:RestoreNoHttpCache=true)

# A copy of the templates with the feed's versions, and the feed itself as the default.
fill_in() {
  local props=$work/content/gears-solution/Directory.Packages.props package available version
  cp -r "$root/content" "$work/content"
  find "$work/content" -type d \( -name bin -o -name obj \) -prune -exec rm -rf {} +
  for package in $(grep -oE 'Include="Gears\.[^"]+"' "$props" | cut -d'"' -f2); do
    available=$(versions "$package")
    version=$({ releases <<<"$available"
      $release || grep -E "^[0-9.]+-$label\.[0-9]+$" <<<"$available" || true; } | highest)
    [ -n "$version" ] || die "No $package release$($release || echo " or $label build") is in the feed yet. Publish it first, then run this again."
    echo "Using $package $version"
    if [ "$package" = Gears.Core ]; then
      set_default gearsDataVersion "$version"
    else
      sed -i "s|\(Include=\"$package\" Version=\"\)[^\"]*|\1$version|" "$props"
    fi
  done
  set_default packageFeed "$source"
}

# Sets a parameter's default in both templates.
set_default() {
  local file
  for file in "$work"/content/*/.template.config/template.json; do
    sed -i "/^    \"$1\": {/,/^    }/ s|\(\"defaultValue\": \"\)[^\"]*|\1$2|" "$file"
    grep -qF "\"defaultValue\": \"$2\"" "$file" || die "$file has no $1 parameter to set."
  done
}

# Installs the package apart from the machine's own templates, creates a project from each template and builds it.
try() {
  local new=(dotnet new --debug:custom-hive "$work/hive") tried=$work/tried
  rm -rf "$work/hive" "$tried"
  "${new[@]}" install "$out/$id.$1.nupkg"
  "${new[@]}" gears-solution -n Acme.Shop -o "$tried/solution"
  "${new[@]}" gears-connector -n Acme.Service -o "$tried/connector" --storage --database
  "${new[@]}" gears-connector -n Acme.Nodes -o "$tried/nodes" --auth none
  dotnet build "$tried/solution/Acme.Shop.slnx" "${restore[@]}"
  dotnet test "$tried/connector/Acme.Service.Tests" "${restore[@]}"
  dotnet test "$tried/nodes/Acme.Nodes.Tests" "${restore[@]}"
}

pack() {
  rm -rf "$out"
  dotnet pack "$project" -c Release -o "$out" "-p:Version=$1" "-p:TemplatesFolder=$work/content"
}

fill_in

if [ "$target" = nuget ]; then
  git -C "$repo" merge-base --is-ancestor HEAD origin/main || die "This commit isn't on main."
  version=$(git -C "$repo" tag --points-at HEAD | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1 || true)
  [ -n "$version" ] || die "This commit has no release tag (v0.1.1). Gitea's main build adds it."
  version=${version#v}
  pack "$version"
  try "$version"
  # A version that's already there is skipped, so this can be run again.
  dotnet nuget push "$out/$id.$version.nupkg" --source "$source" --api-key "$key" --skip-duplicate
  echo "Published $id $version to nuget.org"
  exit
fi

# Two builds at once can pick the same version. The feed takes only the first, so the other picks again.
for attempt in 1 2 3 4 5; do
  version=$(next_version)
  pack "$version"
  [ "$attempt" -gt 1 ] || try "$version"
  if dotnet nuget push "$out/$id.$version.nupkg" --source "$source" --api-key "$key" --allow-insecure-connections; then
    if $release; then
      git -C "$repo" tag "v$version"
      git -C "$repo" push origin "v$version"
    fi
    echo "Published $id $version to $source"
    exit
  fi
  taken=$(versions "$id")
  grep -qxF "$version" <<<"$taken" || die "Publishing $id $version failed."
  echo "$id $version was just published by another build; trying the next version."
done
die "Couldn't get a free version for $id."
