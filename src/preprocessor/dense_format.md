# TVMS Dense Binary Format (`v1`)

This document describes the custom dense binary format used by the TVMS Preprocessor and the OCaml Matching Engine. This format replaces FlatBuffers to allow for direct `mmap` zero-copy parsing in OCaml.

## Endianness
All numerical types are strictly **Little-Endian**.

## File Structure

### 1. Header (13 bytes)
| Offset | Type | Name | Description |
| :--- | :--- | :--- | :--- |
| 0 | `char[4]` | Magic Bytes | `"TVMS"` |
| 4 | `uint8` | Version | `0x01` |
| 5 | `uint64` | Date Epoch | Midnight Unix timestamp in seconds for this trading day. |

### 2. Initial Snapshot (Dynamic Size)
This section defines the starting Limit Order Book state at T=0.

#### Asks Block
| Offset | Type | Name | Description |
| :--- | :--- | :--- | :--- |
| +0 | `uint32` | `NumAsks` | Number of resting asks. |

Then, exactly `NumAsks` contiguous Ask structs follow. Each is **24 bytes**:
| Offset | Type | Name | Description |
| :--- | :--- | :--- | :--- |
| +0 | `uint64` | `id` | Unique synthetic or recovered order ID. |
| +8 | `uint64` | `size` | Size in shares. |
| +16 | `int64` | `price` | Price level. |

#### Bids Block
| Offset | Type | Name | Description |
| :--- | :--- | :--- | :--- |
| +0 | `uint32` | `NumBids` | Number of resting bids. |

Then, exactly `NumBids` contiguous Bid structs follow, identically formatted as 24 bytes each (`id`, `size`, `price`).

### 3. Message Stream (To EOF)
The rest of the file consists of contiguous **34-byte** Message structs. The OCaml engine can simply iterate by jumping `34` bytes forward until it hits EOF.

#### Message Struct (34 Bytes)
| Offset | Type | Name | Description |
| :--- | :--- | :--- | :--- |
| +0 | `uint8` | `event_type` | `0`=Unknown, `1`=Submit, `2`=Cancel, `3`=Delete, `4`=ExecuteVisible, `5`=ExecuteHidden, `6`=CrossTrade, `7`=Halt, `8`=SubmitIOC |
| +1 | `int8` | `direction` | `-1`=Sell, `1`=Buy, `0`=Unknown |
| +2 | `uint64` | `time_ns` | Total nanoseconds since midnight. |
| +10 | `uint64` | `order_id` | Order ID. For `SUBMIT_IOC` events this is a synthetic ID; for other events it is the (synthetic or recovered) resting order ID. |
| +18 | `uint64` | `size` | Size in shares. |
| +26 | `int64` | `price` | Price level. |
