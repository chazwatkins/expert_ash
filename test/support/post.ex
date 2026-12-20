defmodule ExpertAsh.Author do
  use Ash.Resource, domain: ExpertAsh.Blog

  attributes do
    uuid_primary_key(:id)
    attribute(:full_name, :string, description: "Author's name.")
  end

  relationships do
    belongs_to(:manager, __MODULE__)
  end
end

defmodule ExpertAsh.Post do
  use Ash.Resource, domain: ExpertAsh.Blog

  attributes do
    uuid_primary_key(:id)

    attribute :title, :string do
      description("The post heading.")
    end

    attribute(:token, :string, writable?: false, sortable?: false)
  end

  relationships do
    belongs_to(:author, ExpertAsh.Author)
  end

  calculations do
    calculate(:headline, :string, expr(title))
  end

  actions do
    read :published do
      description("Published posts.")
    end

    create :submit do
      accept([:title])
    end

    update :revise do
      accept([:title])
    end
  end

  code_interface do
    define(:list_posts, action: :published)
  end
end

defmodule ExpertAsh.Blog do
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource(ExpertAsh.Author)

    resource ExpertAsh.Post do
      define(:publish, action: :submit)
    end
  end
end
