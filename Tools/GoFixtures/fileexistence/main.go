// Cross-language platform mapping for utils.IsFileExist. No wallet persistence.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"reflect"

	"github.com/ontio/ontology-go-sdk/utils"
)

type record struct {
	Path   string `json:"path"`
	Exists bool   `json:"exists"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	Records  []record `json:"records"`
}

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func export() fixture {
	root, err := os.MkdirTemp("", "ont-go-file-existence-")
	check(err)
	defer os.RemoveAll(root)
	check(os.WriteFile(filepath.Join(root, "file"), []byte("nonsecret fixture"), 0600))
	check(os.Mkdir(filepath.Join(root, "directory"), 0700))
	for link, target := range map[string]string{"file-link": "file", "directory-link": "directory", "dangling-link": "absent"} {
		check(os.Symlink(target, filepath.Join(root, link)))
	}
	result := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "derived platform boundary inputs for utils.IsFileExist: file, directory, live and dangling symlinks, missing path; SDK has no original fixed test for this helper"}
	for _, path := range []string{"file", "directory", "file-link", "directory-link", "dangling-link", "absent", "directory/absent", "file/child"} {
		result.Records = append(result.Records, record{path, utils.IsFileExist(filepath.Join(root, path))})
	}
	return result
}
func main() {
	output := flag.String("output", "", "export deterministic platform fixture")
	verify := flag.String("verify", "", "verify fixture or actual Foundation results")
	flag.Parse()
	expected := export()
	if *verify != "" {
		raw, err := os.ReadFile(*verify)
		check(err)
		var actual fixture
		check(json.Unmarshal(raw, &actual))
		if !reflect.DeepEqual(expected, actual) {
			panic("file existence mapping differs from Go")
		}
		fmt.Println("Go accepted all 8 complete file existence cases")
		return
	}
	if *output == "" {
		panic("specify -output or -verify")
	}
	raw, err := json.MarshalIndent(expected, "", "  ")
	check(err)
	check(os.WriteFile(*output, append(raw, '\n'), 0644))
}
