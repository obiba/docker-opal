#!/bin/bash

# utils
# Set field to value in a properties file, uncommenting "#field=" if present, appending otherwise.
# Key and value go through ENVIRON, so any character in the value (# & / \) is written literally.
set_property () {
  file=$3
  tmpfile=/tmp/`basename ${file}`
  F="$1" V="$2" awk '
    { key = $0; sub(/^#/, "", key); sub(/[ \t]*=.*/, "", key) }
    index($0, "=") && key == ENVIRON["F"] { print ENVIRON["F"] "=" ENVIRON["V"]; found = 1; next }
    { print }
    END { if (!found) print ENVIRON["F"] " = " ENVIRON["V"] }
  ' "$file" > "$tmpfile"
  mv "$tmpfile" "$file"
}

# Legacy parameters
if [ -n "$AGATE_PORT_8444_TCP_ADDR" ] ; then AGATE_HOST=$AGATE_PORT_8444_TCP_ADDR ; fi
if [ -n "$AGATE_PORT_8444_TCP_PORT" ] ; then AGATE_PORT=$AGATE_PORT_8444_TCP_PORT ; fi
if [ -n "$RSERVER_PORT_6312_TCP_ADDR" ] ; then RSERVER_HOST=$RSERVER_PORT_6312_TCP_ADDR ; fi

# Local Opal
export OPAL_LOCAL_URL=http://localhost:8080
if [ -n "$APP_CONTEXT_PATH" ]
then
  export OPAL_LOCAL_URL+=$APP_CONTEXT_PATH
fi

# Make sure conf folder is available
if [ ! -d $OPAL_HOME/conf ]
then
  echo "Preparing default conf in $OPAL_HOME ..."
  mkdir -p $OPAL_HOME/conf
  cp -r /usr/share/opal/conf/* $OPAL_HOME/conf
fi

# Install default plugins
if [ ! -d $OPAL_HOME/plugins ]
then
  echo "Preparing default plugins in $OPAL_HOME ..."
  mkdir -p $OPAL_HOME/plugins
  cp -r /usr/share/opal/plugins/* $OPAL_HOME/plugins
fi

# Configure properties

#
# Opal
#

if [ -n "$APP_URL" ]
then
  set_property "org.obiba.opal.public.url" "$APP_URL" "$OPAL_HOME/conf/opal-config.properties"
fi

if [ -n "$APP_CONTEXT_PATH" ]
then
  set_property "org.obiba.opal.server.context-path" "$APP_CONTEXT_PATH" "$OPAL_HOME/conf/opal-config.properties"
fi

#
# Configuration database
#
# Opal keeps its own configuration (projects, permissions, users, registered databases...) in an
# embedded H2 database under $OPAL_HOME/data/config. Point it at a PostgreSQL server instead with
# POSTGRESCONFIG_HOST. This has to be set before the first start (Opal writes its configuration
# to whatever is configured at that moment), unless POSTGRESCONFIG_MIGRATE_EMBEDDED copies the
# existing embedded configuration over.
#

if [ -n "$POSTGRESCONFIG_HOST" ]
then
  echo "Setting configuration database connection (PostgreSQL)..."

  DB_PORT="5432"
  if [ -n "$POSTGRESCONFIG_PORT" ] ; then DB_PORT=$POSTGRESCONFIG_PORT ; fi
  DB_DB="opal_config"
  if [ -n "$POSTGRESCONFIG_DATABASE" ] ; then DB_DB=$POSTGRESCONFIG_DATABASE ; fi
  DB_USER="opal"
  if [ -n "$POSTGRESCONFIG_USER" ] ; then DB_USER=$POSTGRESCONFIG_USER ; fi
  if [ -z "$POSTGRESCONFIG_PASSWORD" ]
  then
    echo "POSTGRESCONFIG_PASSWORD is required: Opal cannot connect to an external configuration database without one."
    exit 1
  fi

  set_property "config.datasource.url" "jdbc:postgresql://$POSTGRESCONFIG_HOST:$DB_PORT/$DB_DB" "$OPAL_HOME/conf/opal-config.properties"
  set_property "config.datasource.driverClass" "org.postgresql.Driver" "$OPAL_HOME/conf/opal-config.properties"
  set_property "config.datasource.username" "$DB_USER" "$OPAL_HOME/conf/opal-config.properties"
  set_property "config.datasource.password" "$POSTGRESCONFIG_PASSWORD" "$OPAL_HOME/conf/opal-config.properties"
  set_property "config.hibernate.dialect" "org.hibernate.dialect.PostgreSQLDialect" "$OPAL_HOME/conf/opal-config.properties"

  # One-time copy of the embedded H2 configuration (data/config) to PostgreSQL (Opal 6.3.0+).
  # Written either way: the properties file is on the volume, so unsetting the variable must clear it.
  if [ "$POSTGRESCONFIG_MIGRATE_EMBEDDED" = "true" ]
  then
    set_property "config.datasource.migrateEmbedded" "true" "$OPAL_HOME/conf/opal-config.properties"
  else
    set_property "config.datasource.migrateEmbedded" "false" "$OPAL_HOME/conf/opal-config.properties"
  fi

  # Opal refuses to start when its configuration database is unreachable, and a database container
  # started at the same time is usually not ready yet.
  echo "Waiting for $POSTGRESCONFIG_HOST:$DB_PORT..."
  for i in $(seq 1 30)
  do
    if (exec 3<>/dev/tcp/$POSTGRESCONFIG_HOST/$DB_PORT) 2>/dev/null ; then break ; fi
    sleep 2
  done
else
  # Back on the embedded H2 database: an empty URL selects it. The properties file is on the volume, so a
  # previous PostgreSQL setting must be cleared, credentials included (the embedded store would be opened with them).
  for field in datasource.url datasource.driverClass datasource.username datasource.password hibernate.dialect
  do
    set_property "config.$field" "" "$OPAL_HOME/conf/opal-config.properties"
  done
  set_property "config.datasource.migrateEmbedded" "false" "$OPAL_HOME/conf/opal-config.properties"
fi

#
# Agate
#

if [ -n "$AGATE_HOST" ]
  then
  echo "Setting Agate connection..."
  AGATE_URL=$AGATE_HOST
  if [ -n "$AGATE_PORT" ]
  then
    AGATE_URL="$AGATE_HOST:$AGATE_PORT"
  fi
  if [[ ! "$AGATE_URL" =~ ^http ]]
  then
    AGATE_URL="https://$AGATE_URL"
  fi
  set_property "org.obiba.realm.url" "$AGATE_URL" "$OPAL_HOME/conf/opal-config.properties"
elif [ -n "$AGATE_URL" ]
  then
  echo "Setting Agate connection..."
  set_property "org.obiba.realm.url" "$AGATE_URL" "$OPAL_HOME/conf/opal-config.properties"
else
  echo "Disabling default Agate setting as AGATE_HOST is not defined..."
  set_property "org.obiba.realm.url" "" "$OPAL_HOME/conf/opal-config.properties"
fi

if [ -n "$AGATE_APPLICATION_KEY" ]
then
  echo "Setting Agate application key..."
  set_property "org.obiba.realm.service.key" "$AGATE_APPLICATION_KEY" "$OPAL_HOME/conf/opal-config.properties"
fi

#
# Rock R server
#

if [ -n "$ROCK_HOSTS" ]
then
  echo "Setting Rock R server connection..."
  set_property "apps.discovery.rock.hosts" "$ROCK_HOSTS" "$OPAL_HOME/conf/opal-config.properties"
fi

if [ -n "$ROCK_ADMINISTRATOR_USER" ] && [ -n "$ROCK_ADMINISTRATOR_PASSWORD" ]
then
  echo "Setting Rock R server administrator credentials..."
  set_property "rock.default.administrator.username" "$ROCK_ADMINISTRATOR_USER" "$OPAL_HOME/conf/opal-config.properties"
  set_property "rock.default.administrator.password" "$ROCK_ADMINISTRATOR_PASSWORD" "$OPAL_HOME/conf/opal-config.properties"
fi

if [ -n "$ROCK_MANAGER_USER" ] && [ -n "$ROCK_MANAGER_PASSWORD" ]
then
  echo "Setting Rock R server manager credentials..."
  set_property "rock.default.manager.username" "$ROCK_MANAGER_USER" "$OPAL_HOME/conf/opal-config.properties"
  set_property "rock.default.manager.password" "$ROCK_MANAGER_PASSWORD" "$OPAL_HOME/conf/opal-config.properties"
fi

if [ -n "$ROCK_USER_USER" ] && [ -n "$ROCK_USER_PASSWORD" ]
then
  echo "Setting Rock R server user credentials..."
  set_property "rock.default.user.username" "$ROCK_USER_USER" "$OPAL_HOME/conf/opal-config.properties"
  set_property "rock.default.user.password" "$ROCK_USER_PASSWORD" "$OPAL_HOME/conf/opal-config.properties"
fi

# Configure Rock pod specifications
if [ -n "$ROCK_POD_IMAGES_ALLOWED" ]
  then
  echo "Setting Rock pod allowed images..."
  set_property "pods.rock.images.allowed" "$ROCK_POD_IMAGES_ALLOWED" "$OPAL_HOME/conf/opal-config.properties"
fi

if [ -n "$ROCK_POD_SPECS" ]
  then
  echo "Setting Rock pod specifications..."
  set_property "pods.rock.specs" "$ROCK_POD_SPECS" "$OPAL_HOME/conf/opal-config.properties"
fi

#
# R repositories
#

if [ -n "$R_REPOS" ]
then
  set_property "org.obiba.opal.r.repos" "$R_REPOS" "$OPAL_HOME/conf/opal-config.properties"
fi

#
# Cross Site Request Forgery (CSRF)
#

if [ -n "$CSRF_ALLOWED" ]
then
  set_property "csrf.allowed" "$CSRF_ALLOWED" "$OPAL_HOME/conf/opal-config.properties"
fi

if [ -n "$CSRF_ALLOWED_AGENTS" ]
then
  set_property "csrf.allowed-agents" "$CSRF_ALLOWED_AGENTS" "$OPAL_HOME/conf/opal-config.properties"
fi

#
# Cross-Origin Resource Sharing (CORS)
#

if [ -n "$CORS_ALLOWED" ]
then
  set_property "cors.allowed" "$CORS_ALLOWED" "$OPAL_HOME/conf/opal-config.properties"
fi

#
# Administrator password
#

if [ ! -f $OPAL_HOME/.set_password.done ]
then
  echo "Setting password..."
  /opt/opal/bin/set_password.sh
  touch $OPAL_HOME/.set_password.done
fi

# Start opal
if [ ! -f $OPAL_HOME/.first_run.done ]
then
  echo "Starting Opal before first run script..."
  # check if 1st run. Then configure database and datashield.
  /usr/share/opal/bin/opal &
  OPAL_PID=$!
  # Wait for the opal server to be up and running
  echo "Waiting for Opal to be ready..."
  until opal rest -o $OPAL_LOCAL_URL -u administrator -p $OPAL_ADMINISTRATOR_PASSWORD -m GET /system/databases &> /dev/null
  do
    sleep 5
  done
  echo "First run setup..."
  /opt/opal/bin/first_run.sh
  touch $OPAL_HOME/.first_run.done
  echo "First run complete. Stopping background Opal..."
  kill $OPAL_PID
  wait $OPAL_PID
fi

echo "Starting Opal..."
exec /usr/share/opal/bin/opal
