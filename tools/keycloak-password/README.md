# Keycloak Password Tools

Tools for managing passwords in Keycloak realm configurations.

## Password Update Tool

### Overview

The `update_passwords.go` tool automatically generates new random passwords for all users in a Keycloak realm file and updates their password hashes while preserving all other user data.

### Usage

```bash
go run update_passwords.go
```

### What it does

1. **Reads** the Keycloak realm users file (`../../keycloak/realm-data/kagent-dev-users-0.json`)
2. **Generates** secure random passwords for each user (16 characters with mixed case, numbers, and symbols)
3. **Updates** only the `secretData` field in each user's credentials with new password hashes
4. **Preserves** all other user data and file structure exactly as-is
5. **Outputs** a formatted table showing the new passwords for each user

### Password Generation

- **Length**: 16 characters
- **Character set**: `a-z`, `A-Z`, `0-9`, `!@#$%^&*`
- **Hashing**: PBKDF2-SHA256 with 27,500 iterations
- **Salt**: Random 16-byte salt per password

### Example Output

```
=== Generated Credentials ===
==================================================
USERNAME             | PASSWORD
--------------------------------------------------
admin                | o^8bj&uKBE4eIkut
writer               | e1ZFtqTvBo8yOg6R
reader               | &E1C*&TuBp6miMeD
==================================================

Passwords have been updated in the realm file.
```

### Important Notes

- ⚠️ **Backup your realm file** before running this tool
- ✅ **Preserves all data**: Only the password hashes are changed, all other user properties remain intact
- 🔒 **Secure**: Uses cryptographically secure random number generation
- 📝 **Remember to save**: Copy the displayed passwords to your password manager

### File Structure

The tool works with the standard Keycloak realm export format and specifically targets the `secretData` field within each user's credentials array, leaving everything else untouched.

## Requirements

- Go 1.19+
- Access to the realm data files in `../../keycloak/realm-data/`

## Dependencies

- `golang.org/x/crypto/pbkdf2` - for password hashing
- `github.com/google/uuid` - for generating credential IDs