def int_between($lo; $hi): type == "number" and . == floor and . >= $lo and ($hi == null or . <= $hi);
type == "object"
and (keys == ["explanation", "findings", "verdict"])
and (.verdict == "correct" or .verdict == "incorrect")
and (.explanation | type == "string")
and (.findings | type == "array")
and all(.findings[];
  type == "object"
  and (keys == ["body", "end_line", "file", "priority", "start_line", "title"])
  and (.title | type == "string")
  and (.body | type == "string")
  and (.file | type == "string")
  and (.priority == null or (.priority | int_between(0; 3)))
  and (.start_line | int_between(1; null))
  and (.end_line | int_between(1; null)))
