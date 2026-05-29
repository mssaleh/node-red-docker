const falsey = (value) => /^(0|false|no|off)$/i.test(String(value || ""));

const settings = {
  credentialSecret: process.env.NODE_RED_CREDENTIAL_SECRET,

  editorTheme: {
    projects: {
      enabled: !falsey(process.env.NODE_RED_ENABLE_PROJECTS),
    },
  },

  adminAuth: {
    type: "credentials",
    users: [
      {
        username: process.env.NODE_RED_ADMIN_USERNAME || "admin",
        password: process.env.NODE_RED_ADMIN_HASHED_PASSWORD,
        permissions: "*",
      },
    ],
  },
};

if (process.env.NODE_RED_HTTP_USERNAME && process.env.NODE_RED_HTTP_HASHED_PASSWORD) {
  settings.httpNodeAuth = {
    user: process.env.NODE_RED_HTTP_USERNAME,
    pass: process.env.NODE_RED_HTTP_HASHED_PASSWORD,
  };
}

module.exports = settings;
