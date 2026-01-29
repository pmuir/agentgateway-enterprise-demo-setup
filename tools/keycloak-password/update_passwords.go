package main

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io/ioutil"
	"os"
	"path/filepath"
	"strings"

	"golang.org/x/crypto/pbkdf2"
)

type passwordSecretData struct {
	Value                string                 `json:"value"`
	Salt                 string                 `json:"salt"`
	AdditionalParameters map[string]interface{} `json:"additionalParameters"`
}

func generatePassword() string {
	const chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#$%^&*"
	length := 16
	bytes := make([]byte, length)
	_, err := rand.Read(bytes)
	if err != nil {
		panic(err)
	}
	for i, b := range bytes {
		bytes[i] = chars[int(b)%len(chars)]
	}
	return string(bytes)
}

func generateSecretData(password string) string {
	salt := make([]byte, 16)
	_, err := rand.Read(salt)
	if err != nil {
		panic(err)
	}

	iterations := 27500
	keyLen := 32
	key := pbkdf2.Key([]byte(password), salt, iterations, keyLen, sha256.New)

	secretData := passwordSecretData{
		Value:                base64.StdEncoding.EncodeToString(key),
		Salt:                 base64.StdEncoding.EncodeToString(salt),
		AdditionalParameters: make(map[string]interface{}),
	}

	secretDataJson, _ := json.Marshal(secretData)
	return string(secretDataJson)
}

func main() {
	// Read the users file
	realmFile := filepath.Join("..", "..", "keycloak", "realm-data", "demo-realm.json")
	data, err := ioutil.ReadFile(realmFile)
	if err != nil {
		fmt.Printf("Error reading file: %v\n", err)
		os.Exit(1)
	}

	// Parse as generic JSON to preserve all fields
	var realmData map[string]interface{}
	err = json.Unmarshal(data, &realmData)
	if err != nil {
		fmt.Printf("Error parsing JSON: %v\n", err)
		os.Exit(1)
	}

	// Store username/password pairs
	credentials := make(map[string]string)

	// Get the users array
	users, ok := realmData["users"].([]interface{})
	if !ok {
		fmt.Printf("Error: users field not found or not an array\n")
		os.Exit(1)
	}

	// Update each user's password
	for _, userInterface := range users {
		user, ok := userInterface.(map[string]interface{})
		if !ok {
			continue
		}

		username, ok := user["username"].(string)
		if !ok {
			continue
		}

		password := generatePassword()
		credentials[username] = password

		// Get the credentials array
		credentialsArray, ok := user["credentials"].([]interface{})
		if !ok || len(credentialsArray) == 0 {
			continue
		}

		// Update the first credential's secretData
		credential, ok := credentialsArray[0].(map[string]interface{})
		if !ok {
			continue
		}

		// Only update the secretData field, preserve everything else
		credential["secretData"] = generateSecretData(password)
	}

	// Write the updated file with the same formatting
	updatedData, err := json.MarshalIndent(realmData, "", "  ")
	if err != nil {
		fmt.Printf("Error generating JSON: %v\n", err)
		os.Exit(1)
	}

	err = ioutil.WriteFile(realmFile, updatedData, 0644)
	if err != nil {
		fmt.Printf("Error writing file: %v\n", err)
		os.Exit(1)
	}

	// Print the credentials in a nice format
	fmt.Println("\n=== Generated Credentials ===")
	fmt.Println(strings.Repeat("=", 50))
	fmt.Printf("%-20s | %s\n", "USERNAME", "PASSWORD")
	fmt.Println(strings.Repeat("-", 50))

	// Sort by username role (admin first, then writer, then reader)
	order := []string{"admin", "writer", "reader"}
	for _, username := range order {
		if password, ok := credentials[username]; ok {
			fmt.Printf("%-20s | %s\n", username, password)
		}
	}
	fmt.Println(strings.Repeat("=", 50))
	fmt.Println("\nPasswords have been updated in the realm file.")
}
