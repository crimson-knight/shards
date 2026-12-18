# struct Shards::Commands::SBOM::CycloneDXComponent

Shared wire format for the project and its installed dependencies.

## Constructors

### `new(package : Package, source_url : String)`

Uses the locked dependency identity and its installed manifest.

### `new(pull : JSON::PullParser)`

### `new(manifest : Spec)`

Builds the application entry, including the manifest's authors.

### `new(*, __pull_for_json_serializable pull : JSON::PullParser)`

## Instance Methods

### `bom_ref`

### `component_type`

### `description`

### `list_of_authors`

### `list_of_licenses`

### `list_of_references`

### `package_name`

### `purl`

### `version`

## Types

- `Shards::Commands::SBOM::CycloneDXComponent::Author` (struct)
- `Shards::Commands::SBOM::CycloneDXComponent::License` (struct)
- `Shards::Commands::SBOM::CycloneDXComponent::LicenseChoice` (struct)
- `Shards::Commands::SBOM::CycloneDXComponent::Reference` (struct)

