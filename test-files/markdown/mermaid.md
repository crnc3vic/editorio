# Diagrams

```mermaid
flowchart TD
    A[Start] --> B{Is it text?}
    B -->|Yes| C[Open it]
    B -->|No| D[Say why]
    C --> E((End))
```

```mermaid
sequenceDiagram
    participant U as User
    participant E as Editor
    U->>E: Open file
    E-->>U: Show text
```

```mermaid
gantt
    title Plan
    dateFormat YYYY-MM-DD
    section Work
    Write :a1, 2026-01-01, 7d
    Test  :after a1, 3d
```

```mermaid
pie title Files
    "Small" : 70
    "Large" : 30
```

```mermaid
this is not a diagram -->
```

```mermaid
```

```plantuml
@startuml
A -> B: hello
@enduml
```

```dot
digraph { a -> b }
```

~~~mermaid
graph LR; 開始 --> 終了
~~~
