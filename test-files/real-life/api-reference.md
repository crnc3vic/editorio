# Orders API

Base address: `https://api.example.com/v1`

## `GET /orders`

Lists the orders.

| Name | Type | Needed | Description |
|:--|:--|:-:|:--|
| `id` | `string` | ✅ | The id of the item |
| `limit` | `integer` | | From 1 to 100. Default: `20` |
| `filter[status]` | `open` \| `done` | | Only items with this status |

```http
GET /v1/orders HTTP/1.1
Host: api.example.com
Authorization: Bearer <token>
```

```json
{
  "id": "ord_123",
  "total": 1999,
  "currency": "EUR",
  "items": [{ "sku": "A-1", "count": 2 }]
}
```

> [!WARNING]
> An error has the status `4xx` and a body with `error.code`.

---

## `POST /orders`

Makes an order.

| Name | Type | Needed | Description |
|:--|:--|:-:|:--|
| `id` | `string` | ✅ | The id of the item |
| `limit` | `integer` | | From 1 to 100. Default: `20` |
| `filter[status]` | `open` \| `done` | | Only items with this status |

```http
POST /v1/orders HTTP/1.1
Host: api.example.com
Authorization: Bearer <token>
```

```json
{
  "id": "ord_123",
  "total": 1999,
  "currency": "EUR",
  "items": [{ "sku": "A-1", "count": 2 }]
}
```

> [!WARNING]
> An error has the status `4xx` and a body with `error.code`.

---

## `GET /orders/{id}`

Gets one order.

| Name | Type | Needed | Description |
|:--|:--|:-:|:--|
| `id` | `string` | ✅ | The id of the item |
| `limit` | `integer` | | From 1 to 100. Default: `20` |
| `filter[status]` | `open` \| `done` | | Only items with this status |

```http
GET /v1/orders/{id} HTTP/1.1
Host: api.example.com
Authorization: Bearer <token>
```

```json
{
  "id": "ord_123",
  "total": 1999,
  "currency": "EUR",
  "items": [{ "sku": "A-1", "count": 2 }]
}
```

> [!WARNING]
> An error has the status `4xx` and a body with `error.code`.

---

## `PATCH /orders/{id}`

Changes an order.

| Name | Type | Needed | Description |
|:--|:--|:-:|:--|
| `id` | `string` | ✅ | The id of the item |
| `limit` | `integer` | | From 1 to 100. Default: `20` |
| `filter[status]` | `open` \| `done` | | Only items with this status |

```http
PATCH /v1/orders/{id} HTTP/1.1
Host: api.example.com
Authorization: Bearer <token>
```

```json
{
  "id": "ord_123",
  "total": 1999,
  "currency": "EUR",
  "items": [{ "sku": "A-1", "count": 2 }]
}
```

> [!WARNING]
> An error has the status `4xx` and a body with `error.code`.

---

## `DELETE /orders/{id}`

Cancels an order.

| Name | Type | Needed | Description |
|:--|:--|:-:|:--|
| `id` | `string` | ✅ | The id of the item |
| `limit` | `integer` | | From 1 to 100. Default: `20` |
| `filter[status]` | `open` \| `done` | | Only items with this status |

```http
DELETE /v1/orders/{id} HTTP/1.1
Host: api.example.com
Authorization: Bearer <token>
```

```json
{
  "id": "ord_123",
  "total": 1999,
  "currency": "EUR",
  "items": [{ "sku": "A-1", "count": 2 }]
}
```

> [!WARNING]
> An error has the status `4xx` and a body with `error.code`.

---

## `GET /customers`

Lists the customers.

| Name | Type | Needed | Description |
|:--|:--|:-:|:--|
| `id` | `string` | ✅ | The id of the item |
| `limit` | `integer` | | From 1 to 100. Default: `20` |
| `filter[status]` | `open` \| `done` | | Only items with this status |

```http
GET /v1/customers HTTP/1.1
Host: api.example.com
Authorization: Bearer <token>
```

```json
{
  "id": "ord_123",
  "total": 1999,
  "currency": "EUR",
  "items": [{ "sku": "A-1", "count": 2 }]
}
```

> [!WARNING]
> An error has the status `4xx` and a body with `error.code`.

---

## `POST /refunds`

Pays an order back.

| Name | Type | Needed | Description |
|:--|:--|:-:|:--|
| `id` | `string` | ✅ | The id of the item |
| `limit` | `integer` | | From 1 to 100. Default: `20` |
| `filter[status]` | `open` \| `done` | | Only items with this status |

```http
POST /v1/refunds HTTP/1.1
Host: api.example.com
Authorization: Bearer <token>
```

```json
{
  "id": "ord_123",
  "total": 1999,
  "currency": "EUR",
  "items": [{ "sku": "A-1", "count": 2 }]
}
```

> [!WARNING]
> An error has the status `4xx` and a body with `error.code`.

---
