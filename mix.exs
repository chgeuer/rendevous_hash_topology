defmodule RendevousHashTopology.MixProject do
  use Mix.Project

  def project do
    [
      app: :rendevous_hash_topology,
      version: "0.1.0",
      elixir: "~> 1.19-rc",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:rustler, "~> 0.36.2"},
      {
        :rendevous_hash,
        github: "chgeuer/rendevous_hash"
        # path: "../rendevous_hash"
      }
    ]
  end
end
