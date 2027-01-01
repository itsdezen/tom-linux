# Minimal JSON Schema validator for the subset used by
# modules/schema/module.schema.json. Usage:
#   jq -r --slurpfile schema module.schema.json -f validate.jq module.json

def type_ok($t):
  if $t == "object" then type == "object"
  elif $t == "array" then type == "array"
  elif $t == "string" then type == "string"
  elif $t == "boolean" then type == "boolean"
  elif $t == "integer" then (type == "number" and . == floor)
  elif $t == "number" then type == "number"
  else true end;

def validate_schema($s; $path):
  . as $v
  | (
      (if (($s.type? != null) and (($v | type_ok($s.type)) | not))
       then ["\($path): expected type \($s.type), got \($v | type)"]
       else [] end)
      + (if (($s.enum? != null) and (($s.enum | index($v)) == null))
         then ["\($path): must be one of \($s.enum | map(tostring) | join(", "))"]
         else [] end)
      + (if (($s.type? // "") == "string") then
           ((if (($s.minLength? != null) and (($v | length) < $s.minLength))
             then ["\($path): shorter than \($s.minLength) characters"]
             else [] end)
            + (if (($s.maxLength? != null) and (($v | length) > $s.maxLength))
               then ["\($path): longer than \($s.maxLength) characters"]
               else [] end)
            + (if (($s.pattern? != null) and (($v | test($s.pattern)) | not))
               then ["\($path): does not match pattern \($s.pattern)"]
               else [] end))
         else [] end)
      + (if (($v | type) == "array") then
           ((if (($s.minItems? != null) and (($v | length) < $s.minItems))
             then ["\($path): fewer than \($s.minItems) items"]
             else [] end)
            + (if (($s.uniqueItems? == true) and (($v | unique | length) != ($v | length)))
               then ["\($path): items must be unique"]
               else [] end)
            + (if ($s.items? != null)
               then ([$v[] as $item | $item | validate_schema($s.items; $path + "[]")] | add // [])
               else [] end))
         else [] end)
      + (if (($v | type) == "object") then
           ((if ($s.required? != null)
             then [$s.required[] as $r | select(($v | has($r)) | not)
                   | "\($path): missing required property \($r)"]
             else [] end)
            + (if ($s.properties? != null)
               then ([($v | keys[]) as $k | select($s.properties | has($k))
                      | $v[$k] | validate_schema($s.properties[$k]; "\($path).\($k)")] | add // [])
               else [] end)
            + (if ($s.additionalProperties? == false)
               then [($v | keys[]) as $k
                     | select((($s.properties // {}) | has($k)) | not)
                     | "\($path): unknown property \($k)"]
               else [] end)
            + (if (($s.additionalProperties? | type) == "object")
               then ([($v | keys[]) as $k
                      | select((($s.properties // {}) | has($k)) | not)
                      | $v[$k] | validate_schema($s.additionalProperties; "\($path).\($k)")] | add // [])
               else [] end))
         else [] end)
    );

validate_schema($schema[0]; "manifest") | .[]
