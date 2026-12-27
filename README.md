# Gears.Templates

`dotnet new` templates for [Gears](https://github.com/TernaryTech-io/Gears.Core), a self-hosted low-code
builder for data-driven applications.

> Gears is early and actively evolving, so the templates may change. They need the .NET 10 SDK.

## Install

```
dotnet new install Gears.Templates
```

## Create a connector or node types

```
dotnet new gears-connector -n Acme.Dropbox --connectorKey acme-dropbox --storage
dotnet new gears-connector -n Acme.Nodes --auth none
```

The first connects Gears to an outside system; the second is a project of pipeline node types only. Both come
with an example node and tests.

| Option | What it does |
|---|---|
| `--auth` | How it signs in: `none`, `apikey`, `basic`, `bearer`, `custom` (the default), `oauth2-client` or `oauth2-code`. |
| `--storage` | Add a storage, which is also a drive in the File Explorer. |
| `--database` | Add a database whose connection the service resolves. |
| `--options` | Add a pick list for settings. |
| `--nodes false`, `--tests false` | Leave out the example node, or the tests. |

In a project cloned from a Gears server, `gears connectors new` and `gears nodes new` (from `Gears.Cli`) do this
for you.

## Create a solution

```
dotnet new gears-solution -n Acme.Shop --provider PgSql
```

This is the solution a Gears server starts each project from: a model library, an API host and a background
Worker. `--provider` is `Sqlite`, `MsSql`, `PgSql` (the default), `MySql`, `MongoDb` or `LiteDb`.

## Package versions

New projects use the Gears packages that were current when the templates were published. Update the templates with
`dotnet new update`. `--gearsDataVersion` picks another version of Gears.Core, and `--packageFeed` another NuGet
feed for the Gears packages.

## License

[Mozilla Public License 2.0](LICENSE). Copyright 2026-present Ternary Technology, LLC.
