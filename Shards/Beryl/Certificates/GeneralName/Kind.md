# enum Shards::Beryl::Certificates::GeneralName::Kind

The CHOICE alternatives, numbered by their context-specific tags.

## Constants

- `OtherName` = `0_u8`
- `ElectronicMailAddress` = `1_u8`
- `DomainName` = `2_u8`
- `X400Address` = `3_u8`
- `DirectoryName` = `4_u8`
- `ElectronicDataInterchange` = `5_u8`
- `UniformResourceIdentifier` = `6_u8`
- `InternetProtocolAddress` = `7_u8`
- `RegisteredIdentifier` = `8_u8`

## Instance Methods

### `directory_name?`

Returns `true` if this enum value equals `DirectoryName`

### `domain_name?`

Returns `true` if this enum value equals `DomainName`

### `electronic_data_interchange?`

Returns `true` if this enum value equals `ElectronicDataInterchange`

### `electronic_mail_address?`

Returns `true` if this enum value equals `ElectronicMailAddress`

### `internet_protocol_address?`

Returns `true` if this enum value equals `InternetProtocolAddress`

### `other_name?`

Returns `true` if this enum value equals `OtherName`

### `registered_identifier?`

Returns `true` if this enum value equals `RegisteredIdentifier`

### `uniform_resource_identifier?`

Returns `true` if this enum value equals `UniformResourceIdentifier`

### `x400_address?`

Returns `true` if this enum value equals `X400Address`

