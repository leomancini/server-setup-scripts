#!/bin/bash

# Set up variables
SERVER="root.noshado.ws"
USER="leo"
ADMIN_CONTACT="www@noshado.ws"
DOMAINS_DIRECTORY="/home/$USER/domains"
DEFAULT_DOMAIN_FOR_SUBDOMAINS="leo.gd"

# Set up formatting for use later
BOLD='\e[1m'
BOLD_RED='\e[1;31m'
BOLD_GREEN='\e[1;32m'
END_COLOR='\e[0m' # This ends formatting

# Function to convert site name to hyphenated site ID
generate_site_id() {
  echo "$1" | tr '[:upper:]' '[:lower:]' | tr ' ' '-'
}

# Parse CLI arguments
CLI_NAME="" CLI_ID="" CLI_DOMAIN="" CLI_PRIVATE=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --name) CLI_NAME="$2"; shift 2 ;;
    --id) CLI_ID="$2"; shift 2 ;;
    --domain) CLI_DOMAIN="$2"; shift 2 ;;
    --private) CLI_PRIVATE="true"; shift ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

# Site Name: use CLI arg or prompt
if [ -n "$CLI_NAME" ]; then
  SITE_NAME="$CLI_NAME"
else
  read -p "Site Name (Title Case): " SITE_NAME
fi

# Site ID: use CLI arg, auto-derive if name was given via CLI, or prompt
if [ -n "$CLI_ID" ]; then
  SITE_ID="$CLI_ID"
else
  DEFAULT_SITE_ID=$(generate_site_id "$SITE_NAME")
  if [ -n "$CLI_NAME" ]; then
    SITE_ID="$DEFAULT_SITE_ID"
  else
    read -p "Site ID (Default: "${DEFAULT_SITE_ID}"): " SITE_ID
    SITE_ID=${SITE_ID:-$DEFAULT_SITE_ID}
  fi
fi

# Domain: use CLI arg, auto-derive if any CLI args were given, or prompt
if [ -n "$CLI_DOMAIN" ]; then
  DOMAIN_NAME="$CLI_DOMAIN"
else
  DEFAULT_DOMAIN_NAME="$SITE_ID.$DEFAULT_DOMAIN_FOR_SUBDOMAINS"
  if [ -n "$CLI_NAME" ] || [ -n "$CLI_ID" ]; then
    DOMAIN_NAME="$DEFAULT_DOMAIN_NAME"
  else
    read -p "URL (Default: "${DEFAULT_DOMAIN_NAME}"): " DOMAIN_NAME
    DOMAIN_NAME=${DOMAIN_NAME:-$DEFAULT_DOMAIN_NAME}
  fi
fi

# GitHub repo visibility: use CLI flag or prompt
if [ -n "$CLI_PRIVATE" ]; then
  GITHUB_PRIVATE="true"
else
  if [ -n "$CLI_NAME" ] || [ -n "$CLI_ID" ]; then
    GITHUB_PRIVATE="false"
  else
    read -p "Make GitHub repo private? (y/n, Default: n): " PRIVATE_ANSWER
    if [[ "$PRIVATE_ANSWER" =~ ^[Yy] ]]; then
      GITHUB_PRIVATE="true"
    else
      GITHUB_PRIVATE="false"
    fi
  fi
fi

SITE_DIRECTORY="$DOMAINS_DIRECTORY/$DOMAIN_NAME"
HTML_DIRECTORY="$SITE_DIRECTORY/html"
GIT_DIRECTORY="$SITE_DIRECTORY/$DOMAIN_NAME.git"

echo " "
echo "Site Name: $SITE_NAME"
echo "Site ID: $SITE_ID"
echo "URL: https://$DOMAIN_NAME"
echo " "

# Never overwrite an existing site
if [ -e "$SITE_DIRECTORY" ]; then
    echo -e "${BOLD_RED}FAILED${END_COLOR} $SITE_DIRECTORY already exists"
    exit 1
fi

# Create root and public html directories for site
if mkdir -p "$HTML_DIRECTORY"; then
    echo -e "${BOLD_GREEN}SUCCESS${END_COLOR} Created public html directory at $HTML_DIRECTORY"
else
    echo -e "${BOLD_RED}FAILED${END_COLOR} Cannot create public html directory at $HTML_DIRECTORY"
    exit 1
fi

# Create a basic index.html
if echo "<!DOCTYPE html>
<html lang=\"en\">
  <head>
    <meta charset=\"utf-8\" />
    <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\" />
    <title>$SITE_NAME</title>
  </head>
  <body>
    Hello world!
  </body>
</html>" > "$HTML_DIRECTORY/index.html"; then
    echo -e "${BOLD_GREEN}SUCCESS${END_COLOR} Created basic index.html file"
else
    echo -e "${BOLD_RED}FAILED${END_COLOR} Cannot create basic index.html file"
fi

# Create basic gitignore file
if echo '.DS_Store' > "$HTML_DIRECTORY/.gitignore"; then
    echo -e "${BOLD_GREEN}SUCCESS${END_COLOR} Created basic gitignore file"
else
    echo -e "${BOLD_RED}FAILED${END_COLOR} Cannot create basic gitignore file"
fi

# Create a VirtualHost config file that points to the public html directory
if echo "<VirtualHost *:80>

    ServerName $DOMAIN_NAME
    ServerAlias www.$DOMAIN_NAME
    ServerAdmin $ADMIN_CONTACT
    DocumentRoot $HTML_DIRECTORY

    <Directory $HTML_DIRECTORY>
        AllowOverride all
        Require all granted
    </Directory>

    ErrorLog /var/log/apache2/$DOMAIN_NAME-error.log
    CustomLog /var/log/apache2/$DOMAIN_NAME-access.log combined

</VirtualHost>" | sudo tee /etc/apache2/sites-available/$DOMAIN_NAME.conf > /dev/null; then
    echo -e "${BOLD_GREEN}SUCCESS${END_COLOR} Created Apache config file at /etc/apache2/sites-available/$DOMAIN_NAME.conf"
else
    echo -e "${BOLD_RED}FAILED${END_COLOR} Cannot create Apache config file at /etc/apache2/sites-available/$DOMAIN_NAME.conf"
fi

# Enable site in Apache
if sudo a2ensite $DOMAIN_NAME > /dev/null; then
    echo -e "${BOLD_GREEN}SUCCESS${END_COLOR} Enabled site in Apache"
else
    echo -e "${BOLD_RED}FAILED${END_COLOR} Cannot enable site in Apache"
fi

# Reload Apache
if sudo service apache2 reload; then
    echo -e "${BOLD_GREEN}SUCCESS${END_COLOR} Reloaded Apache"
else
    echo -e "${BOLD_RED}FAILED${END_COLOR} Cannot reload Apache"
fi

# Generate SSL certificate with Let's Encrypt
echo "Generating certificate with Let's Encrypt for $DOMAIN_NAME"
if sudo certbot --apache -d $DOMAIN_NAME,www.$DOMAIN_NAME; then
    echo -e "${BOLD_GREEN}SUCCESS${END_COLOR} Generated SSL certificate"
else
    echo -e "${BOLD_RED}FAILED${END_COLOR} Cannot generate SSL certificate"
fi

# Initialize bare Git repository; the public html directory is its work tree
GIT="git --git-dir=$GIT_DIRECTORY --work-tree=$HTML_DIRECTORY"
if git init --bare "$GIT_DIRECTORY" > /dev/null && \
    git --git-dir="$GIT_DIRECTORY" symbolic-ref HEAD refs/heads/main; then
    echo -e "${BOLD_GREEN}SUCCESS${END_COLOR} Created git repository at $GIT_DIRECTORY"
else
    echo -e "${BOLD_RED}FAILED${END_COLOR} Cannot create git repository at $GIT_DIRECTORY"
fi

# Set up a hook that deploys any commits made to this repo
if echo "#!/bin/bash
git --work-tree=$HTML_DIRECTORY --git-dir=$GIT_DIRECTORY checkout main -f
echo -e \"${BOLD_GREEN}SUCCESS${END_COLOR} Deployed main to $HTML_DIRECTORY\"" > "$GIT_DIRECTORY/hooks/post-receive" && \
    chmod +x "$GIT_DIRECTORY/hooks/post-receive"; then
    echo -e "${BOLD_GREEN}SUCCESS${END_COLOR} Created post-receive hook"
else
    echo -e "${BOLD_RED}FAILED${END_COLOR} Cannot create post-receive hook"
fi

# Create deploy workflow
mkdir -p "$HTML_DIRECTORY/.github/workflows"
cat > "$HTML_DIRECTORY/.github/workflows/deploy.yml" << 'WORKFLOW_EOF'
name: Deploy to dreamcompute-leo

on:
  push:
    branches:
      - main

jobs:
  deploy:
    runs-on: ubuntu-latest

    steps:
      - name: Checkout repo
        uses: actions/checkout@v6
        with:
          fetch-depth: 0

      - name: Set up SSH
        run: |
          mkdir -p ~/.ssh
          echo "${{ secrets.DREAMCOMPUTE_DEPLOY_KEY }}" > ~/.ssh/id_ed25519
          chmod 600 ~/.ssh/id_ed25519
          ssh-keyscan root.noshado.ws >> ~/.ssh/known_hosts

      - name: Deploy
        run: |
          git remote add dreamcompute-leo leo@root.noshado.ws:REMOTE_PATH
          git push dreamcompute-leo main
WORKFLOW_EOF

# Replace REMOTE_PATH placeholder with actual path
sed -i "s|REMOTE_PATH|$GIT_DIRECTORY|g" "$HTML_DIRECTORY/.github/workflows/deploy.yml"

# Commit basic code and workflow
if cd "$HTML_DIRECTORY" && $GIT add . && $GIT commit -m "Adding basic template" > /dev/null; then
    echo -e "${BOLD_GREEN}SUCCESS${END_COLOR} Committed initial code to repository"
else
    echo -e "${BOLD_RED}FAILED${END_COLOR} Cannot commit initial code to repository"
fi

# Set up GitHub repository
GITHUB_USER="leomancini"
DEPLOY_KEY_PATH="${DREAMCOMPUTE_DEPLOY_KEY_PATH:-$HOME/.ssh/github_deploy_key}"

if [ "$GITHUB_PRIVATE" = "true" ]; then
  VISIBILITY="--private"
else
  VISIBILITY="--public"
fi

# Create GitHub repo
if gh repo create "$GITHUB_USER/$SITE_ID" $VISIBILITY; then
    echo -e "${BOLD_GREEN}SUCCESS${END_COLOR} Created GitHub repo at github.com/$GITHUB_USER/$SITE_ID"
    GITHUB_REPO_CREATED="true"
else
    echo -e "${BOLD_RED}FAILED${END_COLOR} Cannot create GitHub repo"
fi

# Set deploy key secret (before the first push, so the first Actions run can deploy)
if [ "$GITHUB_REPO_CREATED" = "true" ]; then
    if [ -f "$DEPLOY_KEY_PATH" ]; then
        if gh secret set DREAMCOMPUTE_DEPLOY_KEY --repo "$GITHUB_USER/$SITE_ID" < "$DEPLOY_KEY_PATH"; then
            echo -e "${BOLD_GREEN}SUCCESS${END_COLOR} Set DREAMCOMPUTE_DEPLOY_KEY secret"
        else
            echo -e "${BOLD_RED}FAILED${END_COLOR} Cannot set deploy key secret"
        fi
    else
        echo -e "${BOLD_RED}WARNING${END_COLOR} Deploy key not found at $DEPLOY_KEY_PATH"
        echo "  Set DREAMCOMPUTE_DEPLOY_KEY_PATH env var or place key at ~/.ssh/github_deploy_key"
        echo "  Then run: gh secret set DREAMCOMPUTE_DEPLOY_KEY --repo $GITHUB_USER/$SITE_ID < \$KEY_PATH"
    fi

    $GIT remote add origin "git@github.com:$GITHUB_USER/$SITE_ID.git"
    $GIT push -u origin main
fi

# Show confirmation messages
echo -e "\n------------------------------------"
echo -e "--------------- ${BOLD}DONE${END_COLOR} ---------------"
echo -e "------------------------------------ \n"
echo -e "${BOLD}*** $SITE_ID is now set up! ***${END_COLOR}\n"
echo -e "* Visit ${BOLD}https://$DOMAIN_NAME${END_COLOR} to see the new site"
echo -e "\n* Clone from GitHub and push to deploy:"
echo -e "${BOLD}git clone git@github.com:$GITHUB_USER/$SITE_ID.git${END_COLOR}"
echo -e " "
