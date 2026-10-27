// Read-only AST evidence. Never import the SDK or execute wallet/node test init.
package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"flag"
	"go/ast"
	"go/format"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

type test struct {
	File           string   `json:"file"`
	Name           string   `json:"name"`
	Line           int      `json:"line"`
	SourceSHA256   string   `json:"sourceSHA256"`
	Statements     int      `json:"statements"`
	Calls          []string `json:"calls"`
	StringLiterals []string `json:"stringLiterals"`
	LoopConditions []string `json:"loopConditions"`
}
type field struct {
	File     string `json:"file"`
	Owner    string `json:"owner"`
	Name     string `json:"name"`
	Line     int    `json:"line"`
	Type     string `json:"type"`
	JSONTag  string `json:"jsonTag,omitempty"`
	Embedded bool   `json:"embedded"`
}
type report struct {
	Revision           string              `json:"goSDKRevision"`
	Note               string              `json:"note"`
	Tests              []test              `json:"tests"`
	PublicFields       []field             `json:"publicFields"`
	ExternalNamedTypes []externalNamedType `json:"externalNamedTypes"`
}

type externalNamedType struct {
	File         string `json:"file"`
	Name         string `json:"name"`
	Line         int    `json:"line"`
	Type         string `json:"type"`
	ImportPath   string `json:"importPath"`
	SourceSHA256 string `json:"sourceSHA256"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func render(fset *token.FileSet, node interface{}) string {
	var b bytes.Buffer
	check(format.Node(&b, fset, node))
	return b.String()
}
func expression(n ast.Expr) string {
	switch x := n.(type) {
	case *ast.Ident:
		return x.Name
	case *ast.SelectorExpr:
		return expression(x.X) + "." + x.Sel.Name
	case *ast.CallExpr:
		return expression(x.Fun) + "()"
	case *ast.IndexExpr:
		return expression(x.X) + "[]"
	}
	return "?"
}
func main() {
	root := flag.String("source", "../ontology-go-sdk", "pinned source")
	out := flag.String("output", "", "AST report output")
	flag.Parse()
	fset := token.NewFileSet()
	r := report{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Note: "AST inventory only. Original Go tests and package init are NOT executed. Calls/literals/loop bounds are evidence to review, not assertions that all scenarios or public fields have equivalent Swift behavior.", Tests: []test{}, PublicFields: []field{}, ExternalNamedTypes: []externalNamedType{}}
	check(filepath.Walk(*root, func(path string, info os.FileInfo, err error) error {
		if err != nil {
			return err
		}
		if info.IsDir() {
			if strings.HasPrefix(info.Name(), ".") {
				return filepath.SkipDir
			}
			return nil
		}
		if !strings.HasSuffix(path, ".go") {
			return nil
		}
		source, e := os.ReadFile(path)
		check(e)
		f, e := parser.ParseFile(fset, path, source, 0)
		check(e)
		relative, e := filepath.Rel(*root, path)
		check(e)
		isTest := strings.HasSuffix(path, "_test.go")
		sha := sha256.Sum256(source)
		imports := map[string]string{}
		for _, imp := range f.Imports {
			name, err := strconv.Unquote(imp.Path.Value)
			check(err)
			local := filepath.Base(name)
			if imp.Name != nil {
				local = imp.Name.Name
			}
			imports[local] = name
		}
		for _, decl := range f.Decls {
			if isTest {
				fn, ok := decl.(*ast.FuncDecl)
				if !ok || !strings.HasPrefix(fn.Name.Name, "Test") {
					continue
				}
				row := test{File: relative, Name: fn.Name.Name, Line: fset.Position(fn.Pos()).Line, SourceSHA256: hex.EncodeToString(sha[:]), Statements: len(fn.Body.List), Calls: []string{}, StringLiterals: []string{}, LoopConditions: []string{}}
				calls := map[string]bool{}
				ast.Inspect(fn.Body, func(n ast.Node) bool {
					switch x := n.(type) {
					case *ast.CallExpr:
						calls[expression(x.Fun)] = true
					case *ast.BasicLit:
						if x.Kind == token.STRING {
							row.StringLiterals = append(row.StringLiterals, x.Value)
						}
					case *ast.ForStmt:
						if x.Cond != nil {
							row.LoopConditions = append(row.LoopConditions, render(fset, x.Cond))
						}
					}
					return true
				})
				for c := range calls {
					row.Calls = append(row.Calls, c)
				}
				sort.Strings(row.Calls)
				r.Tests = append(r.Tests, row)
				continue
			}
			gen, ok := decl.(*ast.GenDecl)
			if !ok {
				continue
			}
			for _, spec := range gen.Specs {
				typ, ok := spec.(*ast.TypeSpec)
				if !ok || !typ.Name.IsExported() {
					continue
				}
				if selector, ok := typ.Type.(*ast.SelectorExpr); ok {
					if pkg, ok := selector.X.(*ast.Ident); ok {
						r.ExternalNamedTypes = append(r.ExternalNamedTypes, externalNamedType{
							File: relative, Name: typ.Name.Name, Line: fset.Position(typ.Pos()).Line,
							Type: render(fset, typ.Type), ImportPath: imports[pkg.Name], SourceSHA256: hex.EncodeToString(sha[:]),
						})
					}
				}
				structure, ok := typ.Type.(*ast.StructType)
				if !ok {
					continue
				}
				for _, member := range structure.Fields.List {
					tag := ""
					if member.Tag != nil {
						tag = member.Tag.Value
					}
					if len(member.Names) == 0 {
						r.PublicFields = append(r.PublicFields, field{File: relative, Owner: typ.Name.Name, Name: render(fset, member.Type), Line: fset.Position(member.Pos()).Line, Type: render(fset, member.Type), JSONTag: tag, Embedded: true})
					} else {
						for _, name := range member.Names {
							if name.IsExported() {
								r.PublicFields = append(r.PublicFields, field{File: relative, Owner: typ.Name.Name, Name: name.Name, Line: fset.Position(name.Pos()).Line, Type: render(fset, member.Type), JSONTag: tag})
							}
						}
					}
				}
			}
		}
		return nil
	}))
	sort.Slice(r.Tests, func(i, j int) bool {
		a, b := r.Tests[i], r.Tests[j]
		if a.File == b.File {
			return a.Line < b.Line
		}
		return a.File < b.File
	})
	sort.Slice(r.PublicFields, func(i, j int) bool {
		a, b := r.PublicFields[i], r.PublicFields[j]
		if a.File == b.File {
			return a.Line < b.Line
		}
		return a.File < b.File
	})
	sort.Slice(r.ExternalNamedTypes, func(i, j int) bool {
		a, b := r.ExternalNamedTypes[i], r.ExternalNamedTypes[j]
		if a.File == b.File {
			return a.Line < b.Line
		}
		return a.File < b.File
	})
	encoded, e := json.MarshalIndent(r, "", "  ")
	check(e)
	encoded = append(encoded, '\n')
	if *out == "" {
		os.Stdout.Write(encoded)
	} else {
		check(os.WriteFile(*out, encoded, 0644))
	}
}
