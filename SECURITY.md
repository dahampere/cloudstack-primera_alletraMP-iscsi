# Security

Do not file public issues with array passwords, CloudStack API keys, or session tokens.

Report vulnerabilities privately to the maintainers of the GitHub repository.

This overlay talks to the array over WSAPI (HTTPS) using credentials you put in the storage-pool **details**, not in the plugin binary. Prefer a dedicated WSAPI user with the least rights needed to manage volumes and VLUNs. Use `api_skiptlsvalidation=true` only in labs; in production install the array CA and leave TLS verification on.
