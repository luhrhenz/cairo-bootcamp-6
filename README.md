# ERC-20 Cairo (RestrictedToken)

Sensitive deployment details (addresses, class hashes, transaction hashes, keys) are stored in `.env`.  
Copy `.env.example` to `.env` and fill in your values:

```bash
cp .env.example .env
```

> ⚠️ Never commit `.env` — it is listed in `.gitignore`.

## Deployment Info

See `.env` for:
- Account address, public key, salt, class hash
- Contract class hash and contract address
- Network and RPC URL

## Voyager

Contract can be viewed at:  
`https://sepolia.voyager.online/contract/<CONTRACT_ADDRESS>`

## Commands

### Declare
```bash
sncast --profile default declare --contract-name RestrictedToken
```

### Deploy
```bash
sncast --profile default deploy --class-hash <CONTRACT_CLASS_HASH> --constructor-calldata <ACCOUNT_ADDRESS>
```
