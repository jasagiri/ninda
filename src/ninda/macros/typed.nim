## Type-safe tuple API using Nim macros
##
## Provides compile-time type checking for tuple operations.
## Usage:
##   defineTuple(Task):
##     name: string
##     priority: int64
##
##   let task = Task(name: "work", priority: 1)
##   ts.write(task.toTuple())
##   let result = Task.fromTuple(ts.read(...))

import std/macros
import ../types

macro defineTuple*(name: untyped, body: untyped): untyped =
  ## Define a typed tuple with automatic converters
  ##
  ## Generates:
  ##   - Type object type
  ##   - toTuple(Type): Tuple converter
  ##   - fromTuple(typedesc[Type], Tuple): Type parser
  ##   - TypePattern(...): Pattern builder with optional fields

  let typeName = name
  let patternProcName = ident($name & "Pattern")

  # Collect fields
  var fieldNames: seq[NimNode] = @[]
  var fieldTypes: seq[NimNode] = @[]

  for stmt in body:
    if stmt.kind == nnkCall and stmt.len == 2:
      fieldNames.add(stmt[0])
      # Type is wrapped in StmtList, extract the actual ident
      let typeNode = stmt[1]
      if typeNode.kind == nnkStmtList and typeNode.len > 0:
        fieldTypes.add(typeNode[0])
      else:
        fieldTypes.add(typeNode)

  # 1. Generate object type definition
  var recList = newNimNode(nnkRecList)
  for i in 0..<fieldNames.len:
    recList.add(newIdentDefs(postfix(fieldNames[i], "*"), fieldTypes[i]))

  let typeDef = newNimNode(nnkTypeSection).add(
    newNimNode(nnkTypeDef).add(
      postfix(typeName, "*"),
      newEmptyNode(),
      newNimNode(nnkObjectTy).add(
        newEmptyNode(),
        newEmptyNode(),
        recList
      )
    )
  )

  # 2. Generate toTuple proc
  var toTupleStmts = newNimNode(nnkStmtList)
  # var res: seq[TupleValue] = @[]
  toTupleStmts.add(
    newNimNode(nnkVarSection).add(
      newIdentDefs(
        ident("res"),
        newNimNode(nnkBracketExpr).add(ident("seq"), ident("TupleValue")),
        newNimNode(nnkPrefix).add(ident("@"), newNimNode(nnkBracket))
      )
    )
  )

  for i in 0..<fieldNames.len:
    let fieldName = fieldNames[i]
    toTupleStmts.add(
      newCall(
        newDotExpr(ident("res"), ident("add")),
        newCall(ident("toValue"), newDotExpr(ident("obj"), fieldName))
      )
    )

  toTupleStmts.add(ident("res"))

  let toTupleProc = newProc(
    name = postfix(ident("toTuple"), "*"),
    params = [ident("Tuple"), newIdentDefs(ident("obj"), typeName)],
    body = toTupleStmts
  )

  # 3. Generate fromTuple proc
  var objConstr = newNimNode(nnkObjConstr)
  objConstr.add(typeName)

  for i in 0..<fieldNames.len:
    let idx = newLit(i)
    let fieldName = fieldNames[i]
    let fieldTypeNode = fieldTypes[i]
    var fieldTypeStr = ""
    if fieldTypeNode.kind == nnkIdent:
      fieldTypeStr = $fieldTypeNode
    elif fieldTypeNode.kind == nnkSym:
      fieldTypeStr = $fieldTypeNode

    let accessor = case fieldTypeStr
      of "string": ident("strVal")
      of "int64", "int": ident("intVal")
      of "float64", "float": ident("floatVal")
      of "bool": ident("boolVal")
      else: ident("strVal")  # Default fallback

    objConstr.add(
      newNimNode(nnkExprColonExpr).add(
        fieldName,
        newDotExpr(newNimNode(nnkBracketExpr).add(ident("tup"), idx), accessor)
      )
    )

  let fromTupleProc = newProc(
    name = postfix(ident("fromTuple"), "*"),
    params = [
      typeName,
      newIdentDefs(ident("T"), newNimNode(nnkBracketExpr).add(ident("typedesc"), typeName)),
      newIdentDefs(ident("tup"), ident("Tuple"))
    ],
    body = newStmtList(objConstr)
  )

  # 4. Generate pattern builder proc
  var patternParamList: seq[NimNode] = @[ident("Pattern")]

  var patternStmts = newNimNode(nnkStmtList)
  # var res: seq[TupleValue] = @[]
  patternStmts.add(
    newNimNode(nnkVarSection).add(
      newIdentDefs(
        ident("res"),
        newNimNode(nnkBracketExpr).add(ident("seq"), ident("TupleValue")),
        newNimNode(nnkPrefix).add(ident("@"), newNimNode(nnkBracket))
      )
    )
  )

  for i in 0..<fieldNames.len:
    let fieldName = fieldNames[i]
    let fieldType = fieldTypes[i]
    let optType = newNimNode(nnkBracketExpr).add(ident("Option"), fieldType)
    patternParamList.add(newIdentDefs(fieldName, optType, newCall(ident("none"), fieldType)))

    patternStmts.add(
      newNimNode(nnkIfStmt).add(
        newNimNode(nnkElifBranch).add(
          newCall(newDotExpr(fieldName, ident("isSome"))),
          newCall(
            newDotExpr(ident("res"), ident("add")),
            newCall(ident("toValue"), newCall(newDotExpr(fieldName, ident("get"))))
          )
        ),
        newNimNode(nnkElse).add(
          newCall(newDotExpr(ident("res"), ident("add")), newCall(ident("nilValue")))
        )
      )
    )

  patternStmts.add(ident("res"))

  let patternProc = newProc(
    name = postfix(patternProcName, "*"),
    params = patternParamList,
    body = patternStmts
  )

  result = newStmtList(typeDef, toTupleProc, fromTupleProc, patternProc)

# Re-export types for convenience
export types.Tuple, types.Pattern, types.TupleValue, types.TupleValueKind
export types.toValue, types.nilValue, types.toTuple, types.toPattern
