**The reload works, but two services still need a restart.** The change is in commit `a41c9e2`, and I opened a draft pull request.

| Service | Reads the new password | Time without a connection |
|---|:---:|---:|
| `orders` | Yes | 0 s |
| `billing` | Yes, after the pool drains | 0.4 s |
| `reports` | **No**, it keeps one connection open for hours | - |

## What is left

1. Close old connections in `reports` after ten minutes.
2. Test with **two replicas**:
   - rotate while both serve requests
   - check that the pool drains
3. Ask Maya whether staging can go first.

```go
pool.SetConnMaxLifetime(10 * time.Minute)
```

> The canary fix in OPS-398 touches the same template.

Should I change `reports` too?
